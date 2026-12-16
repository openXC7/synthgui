// toolthread.cpp - see toolthread.h.  Also this program's operator new and delete, which put a tool's allocations in its
// heap, and synthgui_tool_exit, where a linked-in tool's exit() comes (scripts/tool-objects.sh).
#include "toolthread.h"

#include <QDir>
#include <QThread>
#include <atomic>
#include <cerrno>
#include <condition_variable>
#include <csetjmp>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <locale>
#include <map>
#include <mutex>
#include <new>
#include <thread>
#include <vector>

#include <mimalloc.h>

#include "tools/common/toolio.hpp"

#if defined(__GLIBCXX__) || defined(_LIBCPP_VERSION)
#include <cxxabi.h>
#endif

#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#include <malloc.h>
#include <windows.h>
#else
#include <fcntl.h>
#include <getopt.h>
#include <pthread.h>
#include <setjmp.h>
#include <unistd.h>
#if defined(__linux__)
#include <sys/syscall.h>
#endif
#endif
#if defined(__APPLE__)
#include <mach-o/getsect.h>
#include <mach-o/ldsyms.h>
#endif

// ---------------------------------------------------------------- which heap, and Stop
// On a tool's thread while it runs: its heap, whether it is a linked-in tool, and where its exit() goes.  Elsewhere (the
// window, Qt's threads, a tool's own worker threads) tl_heap is null and operator new is malloc.
namespace {
thread_local mi_heap_t* tl_heap = nullptr;
thread_local bool tl_linked = false;
thread_local int tl_code = 0;
#ifdef _WIN32
// MinGW's longjmp unwinds the stack through SEH, running the tool's cleanups (and std::terminate in a noexcept one); the
// builtin pair only restores the registers, as exit() leaves the stack
thread_local void** tl_jmp = nullptr;
#define TOOL_SETJMP(b) __builtin_setjmp(b)
#define TOOL_LONGJMP(b) __builtin_longjmp(b, 1)
#else
thread_local sigjmp_buf* tl_jmp = nullptr;
#define TOOL_SETJMP(b) sigsetjmp(b, 0)
#define TOOL_LONGJMP(b) siglongjmp(*(b), 1)
#endif

std::atomic<bool> g_cancel{false};

// back to the run's start (guarded) with this code: a built-in tool by exception, so its destructors run; a linked-in one
// by longjmp, as its exit() would leave (its catch (...) blocks do not see it, nor its noexcept functions)
[[noreturn]] void bail(int code) {
    if (!tl_linked) throw toolio::Exit{code};
    std::fflush(stdout);
    std::fflush(stderr);
    tl_code = code;
    TOOL_LONGJMP(tl_jmp);
}

void* allocate(size_t n, bool mayStop) {
    if (n == 0) n = 1;
    if (mi_heap_t* h = tl_heap) {
        if (mayStop && g_cancel.load(std::memory_order_relaxed) && tl_jmp) bail(130);
        return mi_heap_malloc(h, n);
    }
    return std::malloc(n);
}
void* allocateAligned(size_t n, size_t align, bool mayStop) {
    if (n == 0) n = 1;
    if (mi_heap_t* h = tl_heap) {
        if (mayStop && g_cancel.load(std::memory_order_relaxed) && tl_jmp) bail(130);
        return mi_heap_malloc_aligned(h, n, align);
    }
#ifdef _WIN32
    return _aligned_malloc(n, align);
#else
    void* p = nullptr;
    return posix_memalign(&p, align < sizeof(void*) ? sizeof(void*) : align, n) ? nullptr : p;
#endif
}
// a block from any tool's heap, on any thread, or from malloc
void release(void* p) noexcept {
    if (!p) return;
    if (mi_any_heap_contains(p)) mi_free(p);
    else std::free(p);
}
void releaseAligned(void* p) noexcept {
    if (!p) return;
    if (mi_any_heap_contains(p)) mi_free(p);
#ifdef _WIN32
    else _aligned_free(p);
#else
    else std::free(p);
#endif
}
// for what the tool's thread allocates on the program's behalf (its output, on its way to the window)
struct SystemHeap {
    mi_heap_t* saved = tl_heap;
    SystemHeap() { tl_heap = nullptr; }
    ~SystemHeap() { tl_heap = saved; }
};
}  // namespace

// The tools' exit(), _exit(), _Exit() and quick_exit() (scripts/tool-objects.sh): the end of the run on a tool's thread,
// else (synthgui --tool NAME, a tool's own worker thread) the end of the program, as before.
extern "C" [[noreturn]] void synthgui_tool_exit(int code) {
    if (tl_jmp) {
        tl_linked = true;
        bail(code);
    }
    std::exit(code);
}
#if defined(__APPLE__)
// A linked-in tool's malloc, calloc, realloc, free and posix_memalign (scripts/tool-objects.sh, Mach-O): from the run's
// heap on the run's thread, which goes when the run ends; elsewhere the C library's. free and realloc take either kind.
extern "C" void* synthgui_tool_malloc(size_t n) {
    if (mi_heap_t* h = tl_heap) return mi_heap_malloc(h, n);
    return std::malloc(n);
}
extern "C" void* synthgui_tool_calloc(size_t n, size_t size) {
    if (mi_heap_t* h = tl_heap) return mi_heap_calloc(h, n, size);
    return std::calloc(n, size);
}
extern "C" void* synthgui_tool_realloc(void* p, size_t n) {
    if (!p) return synthgui_tool_malloc(n);
    if (!mi_any_heap_contains(p)) return std::realloc(p, n);
    if (mi_heap_t* h = tl_heap) return mi_heap_realloc(h, p, n);
    return mi_realloc(p, n);
}
extern "C" void synthgui_tool_free(void* p) { release(p); }
extern "C" int synthgui_tool_posix_memalign(void** p, size_t align, size_t n) {
    if (mi_heap_t* h = tl_heap) {
        *p = mi_heap_malloc_aligned(h, n ? n : 1, align);
        return *p ? 0 : ENOMEM;
    }
    return ::posix_memalign(p, align, n);
}
#include <TargetConditionals.h>
#if TARGET_OS_IPHONE
// iOS: a tool's system() (scripts/ios-deps.sh renames Verilator's): an app runs no other programs
extern "C" int synthgui_no_system(const char* command) {
    if (!command) return 0;  // no command processor
    errno = ENOSYS;
    return -1;
}
#endif
#endif
#ifdef _WIN32
// a MinGW object calls exit() through the import table (__imp_exit), which tool-objects.sh points here
extern "C" void (*__imp_synthgui_tool_exit)(int) = synthgui_tool_exit;
#endif

void* operator new(size_t n) {
    if (void* p = allocate(n, true)) return p;
    throw std::bad_alloc();
}
void* operator new[](size_t n) {
    if (void* p = allocate(n, true)) return p;
    throw std::bad_alloc();
}
void* operator new(size_t n, const std::nothrow_t&) noexcept { return allocate(n, false); }
void* operator new[](size_t n, const std::nothrow_t&) noexcept { return allocate(n, false); }
void* operator new(size_t n, std::align_val_t a) {
    if (void* p = allocateAligned(n, (size_t)a, true)) return p;
    throw std::bad_alloc();
}
void* operator new[](size_t n, std::align_val_t a) {
    if (void* p = allocateAligned(n, (size_t)a, true)) return p;
    throw std::bad_alloc();
}
void* operator new(size_t n, std::align_val_t a, const std::nothrow_t&) noexcept { return allocateAligned(n, (size_t)a, false); }
void* operator new[](size_t n, std::align_val_t a, const std::nothrow_t&) noexcept { return allocateAligned(n, (size_t)a, false); }
void operator delete(void* p) noexcept { release(p); }
void operator delete[](void* p) noexcept { release(p); }
void operator delete(void* p, size_t) noexcept { release(p); }
void operator delete[](void* p, size_t) noexcept { release(p); }
void operator delete(void* p, const std::nothrow_t&) noexcept { release(p); }
void operator delete[](void* p, const std::nothrow_t&) noexcept { release(p); }
void operator delete(void* p, std::align_val_t) noexcept { releaseAligned(p); }
void operator delete[](void* p, std::align_val_t) noexcept { releaseAligned(p); }
void operator delete(void* p, size_t, std::align_val_t) noexcept { releaseAligned(p); }
void operator delete[](void* p, size_t, std::align_val_t) noexcept { releaseAligned(p); }
void operator delete(void* p, std::align_val_t, const std::nothrow_t&) noexcept { releaseAligned(p); }
void operator delete[](void* p, std::align_val_t, const std::nothrow_t&) noexcept { releaseAligned(p); }

namespace toolthread {
namespace {

quint64 systemThreadId() {
#if defined(__APPLE__)
    uint64_t t = 0;
    pthread_threadid_np(nullptr, &t);
    return t;
#elif defined(_WIN32)
    return GetCurrentThreadId();
#elif defined(__linux__)
    return (quint64)syscall(SYS_gettid);
#else
    return (quint64)(quintptr)QThread::currentThreadId();
#endif
}

// ---------------------------------------------------------------- output of a linked-in tool
// Standard output and error go to a pipe that a reader thread empties into the job's output, and standard input reads
// nothing (OpenSTA's Tcl would otherwise wait on the terminal synthgui was started from).
#ifdef _WIN32
int sysPipe(int p[2]) { return _pipe(p, 1 << 16, _O_BINARY | _O_NOINHERIT); }
int sysDup(int fd) { return _dup(fd); }
int sysDup2(int a, int b) { return _dup2(a, b); }
int sysClose(int fd) { return _close(fd); }
int sysRead(int fd, char* b, unsigned n) { return _read(fd, b, n); }
int nullInput() { return _open("NUL", _O_RDONLY | _O_BINARY); }
#else
int sysPipe(int p[2]) {
    if (pipe(p)) return -1;
    fcntl(p[0], F_SETFD, FD_CLOEXEC);  // the tool's children inherit the write end (their output is the tool's), not this
    return 0;
}
int sysDup(int fd) { return fcntl(fd, F_DUPFD_CLOEXEC, 3); }
int sysDup2(int a, int b) { return dup2(a, b); }
int sysClose(int fd) { return close(fd); }
ssize_t sysRead(int fd, char* b, size_t n) {
    for (;;) {
        const ssize_t r = read(fd, b, n);
        if (r >= 0 || errno != EINTR) return r;
    }
}
int nullInput() { return open("/dev/null", O_RDONLY); }
#endif

// the program's own standard output while a capture has fd 1 (console())
std::mutex g_consoleMutex;
int g_console = -1;

class Capture {
public:
    explicit Capture(const std::function<void(const QByteArray&)>& out) {
        std::fflush(stdout);
        std::fflush(stderr);
#ifdef _WIN32
        // a GUI program on Windows may have no standard streams (winconsole.cpp attaches them only to a prompt)
        if (_fileno(stdout) < 0) (void)freopen("NUL", "w", stdout);
        if (_fileno(stderr) < 0) (void)freopen("NUL", "w", stderr);
#endif
        m_fds[0] = fileno(stdout);
        m_fds[1] = fileno(stderr);
        m_fds[2] = 0;
        int p[2];
        if (m_fds[0] < 0 || m_fds[1] < 0 || sysPipe(p)) return;
        std::lock_guard<std::mutex> l(g_consoleMutex);
        for (int i = 0; i < 3; i++) m_saved[i] = sysDup(m_fds[i]);
        g_console = m_saved[0];
        sysDup2(p[1], m_fds[0]);
        sysDup2(p[1], m_fds[1]);
        sysClose(p[1]);
        if (int n = nullInput(); n >= 0) { sysDup2(n, 0); sysClose(n); }
        // a line at a time, as on a terminal, so the log follows the tool (Windows' C library buffers lines whole)
#ifdef _WIN32
        setvbuf(stdout, nullptr, _IONBF, 0);
#else
        setvbuf(stdout, nullptr, _IOLBF, BUFSIZ);
#endif
        m_read = p[0];
        m_reader = std::thread([fd = p[0], out] {
            static constexpr unsigned size = 1 << 16;
            std::vector<char> buf(size);
            for (;;) {
                const auto n = sysRead(fd, buf.data(), size);
                if (n <= 0) break;
                out(QByteArray(buf.data(), (qsizetype)n));
            }
        });
    }
    // everything the tool wrote is through when this returns: the write ends close, the reader sees the end of the pipe
    ~Capture() {
        if (m_read < 0) return;
        std::cout.flush();
        std::cerr.flush();
        std::fflush(stdout);
        std::fflush(stderr);
        {
            std::lock_guard<std::mutex> l(g_consoleMutex);
            for (int i = 0; i < 3; i++) {
                if (m_saved[i] >= 0) { sysDup2(m_saved[i], m_fds[i]); sysClose(m_saved[i]); }
                else sysClose(m_fds[i]);
            }
            g_console = -1;
        }
        m_reader.join();
        sysClose(m_read);
    }

private:
    int m_fds[3] = {-1, -1, -1};
    int m_saved[3] = {-1, -1, -1};
    int m_read = -1;
    std::thread m_reader;
};

// ---------------------------------------------------------------- a linked-in tool's image
// scripts/tool-objects.sh (Mach-O) renames the tool's __data, __bss, __common and __mod_init_func sections to __DATA,
// __sgd_NAME, __sgb_NAME, __sgc_NAME and __sgi_NAME (NAME: the object's name, at most 10 characters), the last as plain
// data, so dyld does not run the constructors. Before each run: the data as it was before the first, the rest zero, then
// the constructors, in their order.
class Image {
public:
    static Image* of(const QString& object) {
#if defined(__APPLE__)
        static std::mutex m;
        static auto* all = new std::map<QString, Image*>;
        std::lock_guard<std::mutex> l(m);
        Image*& img = (*all)[object];
        if (!img) {
            auto* i = new Image;
            const std::string n = object.left(10).toStdString();
            i->m_data = section("__sgd_" + n, &i->m_ndata);
            i->m_bss = section("__sgb_" + n, &i->m_nbss);
            i->m_common = section("__sgc_" + n, &i->m_ncommon);
            unsigned long ninit = 0;
            i->m_init = reinterpret_cast<void (**)()>(section("__sgi_" + n, &ninit));
            i->m_ninit = ninit / sizeof(void*);
            // an object without them (made before tool-objects.sh renamed them): its constructors ran at load
            if (!i->m_data && !i->m_bss && !i->m_common && !i->m_init) { delete i; return nullptr; }
            // nothing of the tool has run yet: its data is as loaded (the snapshot's own memory is the program's)
            i->m_snapshot.assign(i->m_data, i->m_data + i->m_ndata);
            img = i;
        }
        return img;
#else
        (void)object;
        return nullptr;
#endif
    }
    // on the run's thread, its heap set: the constructors allocate from it
    void renew() {
        if (m_ndata) std::memcpy(m_data, m_snapshot.data(), m_ndata);
        if (m_nbss) std::memset(m_bss, 0, m_nbss);
        if (m_ncommon) std::memset(m_common, 0, m_ncommon);
        for (unsigned long k = 0; k < m_ninit; ++k) m_init[k]();
    }

private:
#if defined(__APPLE__)
    static uint8_t* section(const std::string& name, unsigned long* size) {
        *size = 0;
        return getsectiondata(&_mh_execute_header, "__DATA", name.c_str(), size);
    }
#endif
    uint8_t* m_data = nullptr;
    uint8_t* m_bss = nullptr;
    uint8_t* m_common = nullptr;
    unsigned long m_ndata = 0, m_nbss = 0, m_ncommon = 0, m_ninit = 0;
    void (**m_init)() = nullptr;
    std::vector<uint8_t> m_snapshot;
};

// ---------------------------------------------------------------- one run
std::mutex g_idleMutex;
std::condition_variable g_idleCv;
bool g_busy = false;

void setBusy(bool b) {
    { std::lock_guard<std::mutex> l(g_idleMutex); g_busy = b; }
    g_idleCv.notify_all();
}

// Where a linked-in tool was in the middle of a catch block when it called exit(), the C++ runtime still counts that
// exception as being handled on this thread; the next run starts with none.
void dropCaughtExceptions() {
#if defined(__GLIBCXX__) || defined(_LIBCPP_VERSION)
    for (int i = 0; i < 64 && abi::__cxa_current_exception_type(); i++) abi::__cxa_end_catch();
#endif
}

int call(int (*fn)(int, char**), int argc, char** argv, const char* name) {
    try {
        return fn(argc, argv);
    } catch (const toolio::Exit& e) {  // a built-in tool's exit(), or Stop
        return e.code;
    } catch (const std::bad_alloc&) {
        toolio::err("%s: out of memory\n", name);
    } catch (const std::exception& e) {
        toolio::err("%s: %s\n", name, e.what());
    } catch (...) {
        toolio::err("%s: stopped by an exception it did not catch\n", name);
    }
    return 1;
}

// the run, and where exit() and Stop come back to
int guarded(int (*fn)(int, char**), int argc, char** argv, const char* name) {
#ifdef _WIN32
    void* jb[5];
    tl_jmp = jb;
#else
    sigjmp_buf jb;
    tl_jmp = &jb;
#endif
    if (TOOL_SETJMP(jb)) {
        tl_jmp = nullptr;
        dropCaughtExceptions();
        return tl_code;
    }
    const int rc = call(fn, argc, argv, name);
    tl_jmp = nullptr;
    return rc;
}

// the step's variables for the run; the program's own again afterwards
class Environment {
public:
    explicit Environment(const QProcessEnvironment& env) {
        for (const QString& k : env.keys()) {
            const QByteArray key = k.toLocal8Bit(), v = env.value(k).toLocal8Bit();
            const bool had = qEnvironmentVariableIsSet(key.constData());
            const QByteArray old = qgetenv(key.constData());
            if (had && old == v) continue;
            m_saved.push_back({key, had, old});
            qputenv(key.constData(), v);
        }
    }
    ~Environment() {
        for (const Saved& s : m_saved) {
            if (s.had) qputenv(s.key.constData(), s.value);
            else qunsetenv(s.key.constData());
        }
    }

private:
    struct Saved { QByteArray key; bool had; QByteArray value; };
    std::vector<Saved> m_saved;
};

void execute(Job& j, mi_heap_t* heap, Image* img) {
    int rc = 1;
    {
        const QString oldCwd = QDir::currentPath();
        Environment env(j.env);
        const QByteArray name = j.tool.toLocal8Bit();
        std::vector<QByteArray> store;
        for (const QString& a : j.argv) store.push_back(a.toLocal8Bit());
        std::vector<char*> argv;
        for (QByteArray& s : store) argv.push_back(s.data());
        argv.push_back(nullptr);
        if (!QDir::setCurrent(j.cwd)) {
            j.output((j.tool + ": cannot change to " + j.cwd + "\n").toLocal8Bit());
        } else if (j.linked) {
            Capture cap(j.output);
#ifndef _WIN32
            // a tool that reads its options with getopt reads them from the start
#ifdef __GLIBC__
            optind = 0;
#else
            optind = 1;
#endif
#if defined(__APPLE__) || defined(__FreeBSD__)
            optreset = 1;
#endif
#endif
            // the C++ global locale is the program's, as its directory and environment are: back afterwards (nextpnr
            // sets one, with a facet from its heap), and the tool's let go while that heap is still there
            const std::locale locale;
            tl_linked = true;
            tl_heap = heap;
            if (img) img->renew();
            rc = guarded(j.main, (int)store.size(), argv.data(), name.constData());
            tl_heap = nullptr;
            std::locale::global(locale);
        } else {
            struct Sink : toolio::Sink {
                const Job* job;
                void write(bool, const char* d, size_t n) override {
                    SystemHeap sys;
                    job->output(QByteArray(d, (qsizetype)n));
                }
            } sink;
            sink.job = &j;
            toolio::sink = &sink;
            toolio::stop = &g_cancel;
            tl_linked = false;
            tl_heap = heap;
            rc = guarded(j.main, (int)store.size(), argv.data(), name.constData());
            tl_heap = nullptr;
            toolio::stop = nullptr;
            toolio::sink = nullptr;
        }
        QDir::setCurrent(oldCwd);
    }
    if (g_cancel.load() && rc == 0) rc = 130;
    // a fresh image next time: what this run allocated goes now, all at once (the tool's globals that pointed into it
    // are put back before the next run). A tool without one keeps its heap, as its globals may point into it.
    if (img) mi_heap_destroy(heap);
    // the result goes after the output, and before the next run may start (start() waits for the gap)
    j.done(rc);
    setBusy(false);
}

// ---------------------------------------------------------------- a run's thread
// A tool's stack: Verilator recurses deeply on a large design. Address space only; pages are used as the stack grows.
constexpr uint kStack = 256u << 20;

// One per run: its thread-local variables start afresh, as a new process's would. The thread ends with the run.
class Worker final : public QThread {
public:
    explicit Worker(Job j) : m_job(std::move(j)) {
        setObjectName("tool " + m_job.tool);
        setStackSize(kStack);
        start();
        std::unique_lock<std::mutex> l(m_mutex);
        m_cv.wait(l, [this] { return m_id != 0; });
    }
    quint64 id() const { return m_id; }

protected:
    void run() override {
        {
            std::lock_guard<std::mutex> l(m_mutex);
            m_id = systemThreadId();
        }
        m_cv.notify_all();
        Image* img = m_job.linked ? Image::of(m_job.object) : nullptr;
        // a tool without a fresh image keeps this heap after the thread (mimalloc's abandoned pages stay its memory)
        execute(m_job, mi_heap_new(), img);
        m_job = Job();
    }

private:
    std::mutex m_mutex;
    std::condition_variable m_cv;
    quint64 m_id = 0;
    Job m_job;
};

}  // namespace

void console(const QByteArray& b) {
    std::lock_guard<std::mutex> l(g_consoleMutex);
    if (g_console < 0) {
        std::fwrite(b.constData(), 1, (size_t)b.size(), stdout);
        std::fflush(stdout);
        return;
    }
    for (qsizetype done = 0; done < b.size();) {
#ifdef _WIN32
        const int n = _write(g_console, b.constData() + done, (unsigned)(b.size() - done));
#else
        const ssize_t n = write(g_console, b.constData() + done, (size_t)(b.size() - done));
        if (n < 0 && errno == EINTR) continue;
#endif
        if (n <= 0) break;
        done += n;
    }
}

bool waitIdle(int ms) {
    std::unique_lock<std::mutex> l(g_idleMutex);
    return g_idleCv.wait_for(l, std::chrono::milliseconds(ms), [] { return !g_busy; });
}

bool busy() {
    std::lock_guard<std::mutex> l(g_idleMutex);
    return g_busy;
}

bool start(Job job, quint64* threadId) {
    // the previous run has posted its result and is clearing up; its thread ends
    if (!waitIdle(5000)) return false;
    static Worker* last = nullptr;
    if (last) {
        last->wait();
        delete last;
        last = nullptr;
    }
    g_cancel = false;
    setBusy(true);
    last = new Worker(std::move(job));
    if (threadId) *threadId = last->id();
    return true;
}

bool freshImage(const QString& object) {
    Image* img = Image::of(object);
    if (img) img->renew();
    return img != nullptr;
}

void cancel() { g_cancel = true; }

}  // namespace toolthread
