/* the system's own test: palette, a pattern in buffer 1 shown on the LCD, the FPU's answer on the LEDs */
#include "sonata.h"
int main(void) {
    for (int i = 0; i < 16; i++) PALETTE[i] = rgb565(i * 17, 255 - i * 17, (i & 1) * 255);
    volatile uint8_t *fb = FB(1);
    for (int y = 0; y < FB_H; y++)
        for (int x = 0; x < FB_W; x += 2) {
            unsigned a = ((x >> 3) + (y >> 3)) & 15, b = (x == y || x + 1 == y) ? 15 : a;
            fb[y * (FB_W / 2) + x / 2] = (uint8_t)(a | b << 4);
        }
    BOARD_SHOW = 1;
    volatile double two = 2.0;
    double r = __builtin_sqrt(two) * 100.0;   /* 141 */
    BOARD_LED = (uint64_t)r;
    for (;;) ;
}
