#pragma once
#include <sys/types.h>
uid_t getuid(void);
pid_t getpid(void);
pid_t fork(void);
int execl(const char *, const char *, ...);
unsigned sleep(unsigned);
int usleep(unsigned);
int unlink(const char *);
int access(const char *, int);
int close(int);
ssize_t read(int, void *, size_t);
ssize_t write(int, const void *, size_t);
