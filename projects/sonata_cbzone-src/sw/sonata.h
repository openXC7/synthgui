/* legend64_sonata's devices (see legend64_sonata.sv) */
#pragma once
#include <stdint.h>
#define MTIME      (*(volatile uint64_t *)0x0200bff8)
#define BOARD_LED  (*(volatile uint64_t *)0x20000000)  /* write LEDs; read {js << 8, LEDs} */
#define BOARD_HZ   (*(volatile uint64_t *)0x20000008)
#define BOARD_SHOW (*(volatile uint64_t *)0x20000010)  /* write: buffer to show; read: {frames << 1, shown} */
#define PALETTE    ((volatile uint64_t *)0x20000100)   /* 16 entries, RGB565, 8 bytes apart */
#define FB(b)      ((volatile uint8_t *)(uintptr_t)(0x30000000u + 0x4000u * (unsigned)(b)))
enum { JS_LEFT = 1, JS_UP = 2, JS_PRESS = 4, JS_DOWN = 8, JS_RIGHT = 16 };
enum { FB_W = 160, FB_H = 128 };
static inline unsigned js_read(void) { return (unsigned)(BOARD_LED >> 8) & 31; }
static inline uint16_t rgb565(unsigned r, unsigned g, unsigned b) { return (uint16_t)(((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)); }
