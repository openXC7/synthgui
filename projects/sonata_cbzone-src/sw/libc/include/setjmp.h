#pragma once
typedef long jmp_buf[26];   /* ra, sp, s0-s11, fs0-fs11 */
int setjmp(jmp_buf) __attribute__((returns_twice));
void longjmp(jmp_buf, int) __attribute__((noreturn));
