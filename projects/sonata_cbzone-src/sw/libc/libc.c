/* The small C library of the legend64 Sonata programs: strings, formatted printing, a heap, time from the core's
 * cycle counter, and "not available" for files, processes and users (there are none).  printf goes to the UART when
 * the system has one (the debug build, SONATA_UART) and nowhere otherwise. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <errno.h>
#include <signal.h>
#include <time.h>
#include <unistd.h>
#include <pwd.h>
#include <sys/time.h>
#include <sys/file.h>
#include <sys/wait.h>
#include "../sonata.h"

int errno;
FILE *stdin = (FILE *)1, *stdout = (FILE *)2, *stderr = (FILE *)3;

/* ---- memory and strings */
/* memset and memcpy a 64-bit word at a time where both ends allow it (GNU Chess copies 4 KB boards); the compiler
 * must not turn these loops back into calls of themselves */
__attribute__((optimize("no-tree-loop-distribute-patterns")))
void *memset(void *d, int c, size_t n) {
    unsigned char *p = d;
    while (n && ((uintptr_t)p & 7)) { *p++ = (unsigned char)c; n--; }
    uint64_t w = 0x0101010101010101ull * (unsigned char)c;
    for (; n >= 8; n -= 8, p += 8) *(uint64_t *)p = w;
    while (n--) *p++ = (unsigned char)c;
    return d;
}
__attribute__((optimize("no-tree-loop-distribute-patterns")))
void *memcpy(void *d, const void *s, size_t n) {
    unsigned char *p = d;
    const unsigned char *q = s;
    if ((((uintptr_t)p ^ (uintptr_t)q) & 7) == 0) {
        while (n && ((uintptr_t)p & 7)) { *p++ = *q++; n--; }
        for (; n >= 8; n -= 8, p += 8, q += 8) *(uint64_t *)p = *(const uint64_t *)q;
    }
    while (n--) *p++ = *q++;
    return d;
}
void *memmove(void *d, const void *s, size_t n) {
    unsigned char *p = d; const unsigned char *q = s;
    if (p < q) while (n--) *p++ = *q++;
    else { p += n; q += n; while (n--) *--p = *--q; }
    return d;
}
int memcmp(const void *a, const void *b, size_t n) {
    const unsigned char *p = a, *q = b;
    for (; n; n--, p++, q++) if (*p != *q) return *p - *q;
    return 0;
}
size_t strlen(const char *s) { const char *p = s; while (*p) p++; return (size_t)(p - s); }
char *strcpy(char *d, const char *s) { char *r = d; while ((*d++ = *s++)) ; return r; }
char *strncpy(char *d, const char *s, size_t n) { char *r = d; while (n && (*d = *s)) { d++; s++; n--; } while (n--) *d++ = 0; return r; }
char *strcat(char *d, const char *s) { strcpy(d + strlen(d), s); return d; }
int strcmp(const char *a, const char *b) { while (*a && *a == *b) { a++; b++; } return (unsigned char)*a - (unsigned char)*b; }
int strncmp(const char *a, const char *b, size_t n) {
    for (; n; n--, a++, b++) { if (*a != *b) return (unsigned char)*a - (unsigned char)*b; if (!*a) break; }
    return 0;
}
char *strchr(const char *s, int c) { for (;; s++) { if (*s == (char)c) return (char *)s; if (!*s) return 0; } }
char *strrchr(const char *s, int c) { const char *r = 0; for (;; s++) { if (*s == (char)c) r = s; if (!*s) return (char *)r; } }
char *strdup(const char *s) { char *d = malloc(strlen(s) + 1); return d ? strcpy(d, s) : 0; }
char *strerror(int e) { (void)e; return "error"; }

/* ---- the heap: from the end of the program up to 16 KiB below the stack; free() keeps nothing */
extern char _heap_start[], _stack_top[];
static char *brk_p = _heap_start;
void *malloc(size_t n) {
    n = (n + 15) & ~(size_t)15;
    if (brk_p + n > _stack_top - 16384) return 0;
    void *p = brk_p;
    brk_p += n;
    return p;
}
void *calloc(size_t a, size_t b) { void *p = malloc(a * b); if (p) memset(p, 0, a * b); return p; }
void *realloc(void *p, size_t n) { void *q = malloc(n); if (q && p) memcpy(q, p, n); return q; }
void free(void *p) { (void)p; }

/* ---- numbers */
int abs(int x) { return x < 0 ? -x : x; }
long labs(long x) { return x < 0 ? -x : x; }
long strtol(const char *s, char **end, int base) {
    long v = 0; int neg = 0;
    while (*s == ' ' || *s == '\t') s++;
    if (*s == '-' || *s == '+') neg = *s++ == '-';
    if (!base) base = (s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) ? 16 : s[0] == '0' ? 8 : 10;
    if (base == 16 && s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) s += 2;
    for (;; s++) {
        int d = *s >= '0' && *s <= '9' ? *s - '0' : *s >= 'a' && *s <= 'z' ? *s - 'a' + 10 : *s >= 'A' && *s <= 'Z' ? *s - 'A' + 10 : 99;
        if (d >= base) break;
        v = v * base + d;
    }
    if (end) *end = (char *)s;
    return neg ? -v : v;
}
int atoi(const char *s) { return (int)strtol(s, 0, 10); }
long atol(const char *s) { return strtol(s, 0, 10); }
double strtod(const char *s, char **end) {
    double v = 0, f = 1; int neg = 0;
    while (*s == ' ') s++;
    if (*s == '-' || *s == '+') neg = *s++ == '-';
    while (*s >= '0' && *s <= '9') v = v * 10 + (*s++ - '0');
    if (*s == '.') for (s++; *s >= '0' && *s <= '9'; s++) v += (*s - '0') * (f /= 10);
    if (end) *end = (char *)s;
    return neg ? -v : v;
}
double atof(const char *s) { return strtod(s, 0); }
static uint64_t seed = 88172645463325252ull;
long random(void) { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return (long)(seed >> 33); }
void srandom(unsigned s) { seed = s ? s : 88172645463325252ull; }
int rand(void) { return (int)random(); }
void srand(unsigned s) { srandom(s); }

/* ---- formatted printing: %d %i %u %x %X %o %c %s %f %e %g %p %%, flags - 0 + space, width, precision, l, h */
typedef struct { char *buf; size_t cap, len; } out_t;
static void put(out_t *o, char c) { if (o->len + 1 < o->cap) o->buf[o->len] = c; o->len++; }
static void pad(out_t *o, int n, char c) { while (n-- > 0) put(o, c); }
static void emit(out_t *o, const char *s, int n, int width, int left, char padc, char sign) {
    int total = n + (sign != 0);
    if (!left && padc == ' ') pad(o, width - total, ' ');
    if (sign) put(o, sign);
    if (!left && padc == '0') pad(o, width - total, '0');
    while (n--) put(o, *s++);
    if (left) pad(o, width - total, ' ');
}
int vsnprintf(char *buf, size_t cap, const char *f, va_list ap) {
    out_t o = { buf, cap, 0 };
    char tmp[64];
    for (; *f; f++) {
        if (*f != '%') { put(&o, *f); continue; }
        int left = 0, plus = 0, space = 0, width = 0, prec = -1, lng = 0; char padc = ' ';
        for (f++;; f++) {
            if (*f == '-') left = 1; else if (*f == '0') padc = '0'; else if (*f == '+') plus = 1;
            else if (*f == ' ') space = 1; else if (*f == '#') ; else break;
        }
        if (*f == '*') { width = va_arg(ap, int); f++; } else while (*f >= '0' && *f <= '9') width = width * 10 + *f++ - '0';
        if (*f == '.') { prec = 0; f++; if (*f == '*') { prec = va_arg(ap, int); f++; } else while (*f >= '0' && *f <= '9') prec = prec * 10 + *f++ - '0'; }
        while (*f == 'l' || *f == 'h' || *f == 'z') { if (*f == 'l' || *f == 'z') lng++; f++; }
        if (left) padc = ' ';
        char sign = 0; int n = 0;
        switch (*f) {
        case 'd': case 'i': {
            long v = lng ? va_arg(ap, long) : va_arg(ap, int);
            unsigned long u = v < 0 ? -(unsigned long)v : (unsigned long)v;
            sign = v < 0 ? '-' : plus ? '+' : space ? ' ' : 0;
            do tmp[sizeof tmp - ++n] = (char)('0' + u % 10); while (u /= 10);
            while (prec > n) tmp[sizeof tmp - ++n] = '0';
            emit(&o, tmp + sizeof tmp - n, n, width, left, prec >= 0 ? ' ' : padc, sign);
            break;
        }
        case 'u': case 'x': case 'X': case 'o': case 'p': {
            unsigned long u = *f == 'p' ? (unsigned long)va_arg(ap, void *) : lng ? va_arg(ap, unsigned long) : va_arg(ap, unsigned);
            unsigned b = *f == 'u' ? 10 : *f == 'o' ? 8 : 16;
            const char *dig = *f == 'X' ? "0123456789ABCDEF" : "0123456789abcdef";
            do tmp[sizeof tmp - ++n] = dig[u % b]; while (u /= b);
            while (prec > n) tmp[sizeof tmp - ++n] = '0';
            emit(&o, tmp + sizeof tmp - n, n, width, left, padc, 0);
            break;
        }
        case 'c': tmp[0] = (char)va_arg(ap, int); emit(&o, tmp, 1, width, left, ' ', 0); break;
        case 's': {
            const char *s = va_arg(ap, const char *);
            if (!s) s = "(null)";
            n = (int)strlen(s);
            if (prec >= 0 && n > prec) n = prec;
            emit(&o, s, n, width, left, ' ', 0);
            break;
        }
        case 'f': case 'e': case 'g': case 'F': case 'E': case 'G': {
            double v = va_arg(ap, double);
            if (prec < 0) prec = 6;
            if (prec > 9) prec = 9;
            sign = v < 0 ? '-' : plus ? '+' : space ? ' ' : 0;
            if (v < 0) v = -v;
            double scale = 1; for (int i = 0; i < prec; i++) scale *= 10;
            unsigned long whole = (unsigned long)v, frac = (unsigned long)((v - (double)whole) * scale + 0.5);
            if (frac >= (unsigned long)scale) { whole++; frac -= (unsigned long)scale; }
            for (int i = 0; i < prec; i++) { tmp[sizeof tmp - ++n] = (char)('0' + frac % 10); frac /= 10; }
            if (prec) tmp[sizeof tmp - ++n] = '.';
            do tmp[sizeof tmp - ++n] = (char)('0' + whole % 10); while (whole /= 10);
            emit(&o, tmp + sizeof tmp - n, n, width, left, padc, sign);
            break;
        }
        case '%': put(&o, '%'); break;
        default: put(&o, '%'); if (*f) put(&o, *f); else f--; break;
        }
    }
    if (cap) buf[o.len < cap ? o.len : cap - 1] = 0;
    return (int)o.len;
}
int snprintf(char *b, size_t n, const char *f, ...) { va_list ap; va_start(ap, f); int r = vsnprintf(b, n, f, ap); va_end(ap); return r; }
int sprintf(char *b, const char *f, ...) { va_list ap; va_start(ap, f); int r = vsnprintf(b, (size_t)-1 >> 1, f, ap); va_end(ap); return r; }

#define UART_THR (*(volatile uint8_t *)0x10000000)
#define UART_LSR (*(volatile uint8_t *)0x10000005)
int putchar(int c) {
#ifdef SONATA_UART
    if (c == '\n') { while (!(UART_LSR & 0x20)) ; UART_THR = '\r'; }
    while (!(UART_LSR & 0x20)) ;
    UART_THR = (uint8_t)c;
#endif
    return c;
}
int fputc(int c, FILE *f) { (void)f; return putchar(c); }
int fputs(const char *s, FILE *f) { while (*s) fputc(*s++, f); return 0; }
int puts(const char *s) { fputs(s, stdout); putchar('\n'); return 0; }
int vfprintf(FILE *f, const char *fmt, va_list ap) { char b[256]; int r = vsnprintf(b, sizeof b, fmt, ap); fputs(b, f); return r; }
int printf(const char *fmt, ...) { va_list ap; va_start(ap, fmt); int r = vfprintf(stdout, fmt, ap); va_end(ap); return r; }
int fprintf(FILE *f, const char *fmt, ...) { va_list ap; va_start(ap, fmt); int r = vfprintf(f, fmt, ap); va_end(ap); return r; }
int fflush(FILE *f) { (void)f; return 0; }
void perror(const char *s) { fprintf(stderr, "%s: error\n", s); }
void __assert_fail(const char *e, const char *file, int line) {
    printf("assertion failed: %s (%s:%d)\n", e, file, line);
    BOARD_LED = 0xAA;
    for (;;) ;
}

static int memchr_set(const char *set, size_t n, char c) { for (size_t i = 0; i < n; i++) if (set[i] == c) return 1; return 0; }

/* ---- sscanf: %d %u %x %ld %f %s %c %[...] and literal text */
int sscanf(const char *s, const char *f, ...) {
    va_list ap; va_start(ap, f);
    int got = 0;
    while (*f) {
        if (*f == ' ') { while (*s == ' ' || *s == '\t' || *s == '\n') s++; f++; continue; }
        if (*f != '%') { if (*s != *f) break; s++; f++; continue; }
        f++;
        int width = 0, lng = 0;
        while (*f >= '0' && *f <= '9') width = width * 10 + *f++ - '0';
        while (*f == 'l' || *f == 'h') { if (*f == 'l') lng = 1; f++; }
        char c = *f++;
        if (c != 'c' && c != '[') while (*s == ' ' || *s == '\t' || *s == '\n') s++;
        if (!*s) break;
        if (c == 'd' || c == 'u' || c == 'x' || c == 'X') {
            char buf[32]; int n = 0;
            while (s[n] && (!width || n < width) && n < 31 &&
                   ((s[n] >= '0' && s[n] <= '9') || (n == 0 && s[n] == '-') ||
                    ((c == 'x' || c == 'X') && ((s[n] >= 'a' && s[n] <= 'f') || (s[n] >= 'A' && s[n] <= 'F'))))) { buf[n] = s[n]; n++; }
            if (!n) break;
            buf[n] = 0; s += n;
            long v = strtol(buf, 0, c == 'x' || c == 'X' ? 16 : 10);
            if (lng) *va_arg(ap, long *) = v; else *va_arg(ap, int *) = (int)v;
        } else if (c == 'f') {
            char *e; double v = strtod(s, &e);
            if (e == s) break;
            s = e;
            if (lng) *va_arg(ap, double *) = v; else *va_arg(ap, float *) = (float)v;
        } else if (c == 's') {
            char *d = va_arg(ap, char *);
            while (*s && *s != ' ' && *s != '\t' && *s != '\n') *d++ = *s++;
            *d = 0;
        } else if (c == 'c') {
            *va_arg(ap, char *) = *s++;
        } else if (c == '[') {
            int neg = *f == '^'; if (neg) f++;
            const char *set = f; while (*f && *f != ']') f++;
            size_t setn = (size_t)(f - set); if (*f) f++;
            char *d = va_arg(ap, char *);
            while (*s) { int in = memchr_set(set, setn, *s); if (in == neg) break; *d++ = *s++; }
            *d = 0;
        } else break;
        got++;
    }
    va_end(ap);
    return got;
}

/* ---- time, from the cycle counter */
int gettimeofday(struct timeval *tv, void *tz) {
    (void)tz;
    uint64_t hz = BOARD_HZ, t = MTIME;
    tv->tv_sec = (time_t)(t / hz);
    tv->tv_usec = (suseconds_t)((t % hz) * 1000000 / hz);
    return 0;
}
time_t time(time_t *t) { time_t v = (time_t)(MTIME / BOARD_HZ); if (t) *t = v; return v; }
int usleep(unsigned us) { uint64_t end = MTIME + (uint64_t)us * BOARD_HZ / 1000000; while (MTIME < end) ; return 0; }
unsigned sleep(unsigned s) { usleep(s * 1000000u); return 0; }
int select(int n, fd_set *r, fd_set *w, fd_set *e, struct timeval *tv) {
    (void)n; (void)r; (void)w; (void)e;
    if (tv) usleep((unsigned)(tv->tv_sec * 1000000 + tv->tv_usec));
    return 0;
}
char *ctime(const time_t *t) { (void)t; return "\n"; }
struct tm *localtime(const time_t *t) { static struct tm tm; (void)t; return &tm; }

/* ---- no files, processes or users */
FILE *fopen(const char *p, const char *m) { (void)p; (void)m; errno = ENOENT; return 0; }
int fclose(FILE *f) { (void)f; return 0; }
char *fgets(char *b, int n, FILE *f) { (void)b; (void)n; (void)f; return 0; }
int feof(FILE *f) { (void)f; return 1; }
size_t fread(void *p, size_t a, size_t b, FILE *f) { (void)p; (void)a; (void)b; (void)f; return 0; }
size_t fwrite(const void *p, size_t a, size_t b, FILE *f) { (void)p; (void)f; return a * b; }
int fseek(FILE *f, long o, int w) { (void)f; (void)o; (void)w; return -1; }
void rewind(FILE *f) { (void)f; }
int open(const char *p, int fl, ...) { (void)p; (void)fl; return -1; }
int close(int fd) { (void)fd; return 0; }
ssize_t read(int fd, void *b, size_t n) { (void)fd; (void)b; (void)n; return 0; }
ssize_t write(int fd, const void *b, size_t n) { (void)fd; const char *p = b; for (size_t i = 0; i < n; i++) putchar(p[i]); return (ssize_t)n; }
int unlink(const char *p) { (void)p; return -1; }
int access(const char *p, int m) { (void)p; (void)m; return -1; }
int flock(int fd, int op) { (void)fd; (void)op; return 0; }
char *getenv(const char *n) { (void)n; return 0; }
uid_t getuid(void) { return 0; }
pid_t getpid(void) { return 1; }
pid_t fork(void) { return -1; }
int execl(const char *p, const char *a, ...) { (void)p; (void)a; return -1; }
pid_t wait(int *s) { (void)s; return -1; }
struct passwd *getpwuid(uid_t u) { static struct passwd pw = { "player", "/", 0 }; (void)u; return &pw; }
sighandler_t signal(int s, sighandler_t h) { (void)s; (void)h; return SIG_DFL; }
void exit(int code) { printf("exit %d\n", code); BOARD_LED = 0xF0 | (code & 15); for (;;) ; }
void abort(void) { exit(134); }
