// toolthread.h - the tools a step names run inside this program, never as a copy of it started again.
//
// Each run of a tool (a built-in converter from tools/, or a third-party tool linked in from tools/embedded/) has a thread
// of its own, and a mimalloc heap of its own on that thread: whatever the tool allocates with operator new comes from its
// heap (C malloc stays the C library's, so memory a C library hands back is freed where it came from).
//
// A linked-in tool was written to run once in a process (Verilator's V3Global::boot asserts as much), so each run starts
// as a new process would. On macOS and iOS (scripts/tool-objects.sh gives the tool's data, zero-filled data and static
// constructors sections of their own, and dyld does not run those constructors): its data is put back as it was loaded,
// its zero-filled data zeroed, its constructors run, and when it ends its heap goes, with all it allocated. The new thread
// starts its thread-local variables afresh (ABC's, in Verilator). Elsewhere, and for the built-in tools, the heap and the
// globals are kept between runs.
//
// One project is open and its steps run one after another, so at most one tool runs at a time.  While a linked-in tool
// runs, this process's standard output and error are the step's log, its current directory is the step's, and its
// environment has the step's variables; all go back afterwards.  The built-in tools print through toolio (tools/common)
// instead.  A linked-in tool's exit() ends the run, not the program (scripts/tool-objects.sh gives each tool an exit()
// of its own that comes back here), and Stop ends a run at the tool's next allocation or (built-in) output.
#pragma once

#include <QByteArray>
#include <QProcessEnvironment>
#include <QString>
#include <functional>

namespace toolthread {

struct Job {
    QString tool;                          // the program's name (nextpnr-himbaechel, fasm2frames), for the thread's name
    QString object;                        // a linked-in tool's object (embedded::Tool::object), for a fresh image
    bool linked = false;                   // a third-party tool (tools/embedded/): output by file descriptor, exit() caught
    int (*main)(int, char**) = nullptr;
    QStringList argv;                      // argv[0] is the tool's name
    QString cwd;
    QProcessEnvironment env;               // variables that differ from this process's are set for the run
    std::function<void(const QByteArray&)> output;  // what the tool prints, in order; called on another thread
    std::function<void(int code)> done;    // after the last output; called on the tool's thread
};

// a linked-in tool's image as loaded, its constructors run (above); false if this system has no image to renew (the
// constructors ran at load). For `synthgui --tool NAME`, which runs the tool on the main thread.
bool freshImage(const QString& object);
// start the job on a thread of its own and return that thread's id (as the system numbers threads); false if a tool runs
bool start(Job job, quint64* threadId);
bool busy();
// Stop: the running tool stops at its next allocation, or a built-in tool at its next output; its result is 130
void cancel();
// wait until no tool runs, at most ms milliseconds; false if one still does
bool waitIdle(int ms);
// write to this program's own standard output, which while a linked-in tool runs is not fd 1 (that is the tool's log)
void console(const QByteArray& b);

}  // namespace toolthread
