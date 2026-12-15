/* cbzone on legend64 and the Sonata board: what HelloGLKit's draw.c, MTKRenderer and view controller do on iOS, for
 * the board.  The game (cbzone/, Todd W. Mummert's C port, with this port's missing.c and table.c) is unchanged; this
 * file draws its lines into the back framebuffer, turns the joystick into the iOS port's tilt (myaccel) and taps
 * (mytouch), and shows a frame at a time.
 *
 * The game's window, 1000 x 710, is drawn into 160 x 113 pixels in the middle of the 160 x 128 panel.  Colours are
 * given palette entries as they first appear (0 is the black background).  Pressing the stick leaves the intro and
 * fires; at the end of a game it starts the next. */
#include <setjmp.h>
#include "c_includes.h"
#include "sonata.h"

int exited = 0, intro = 1;
char *TANKDIR = "/";
float _rotation;
static jmp_buf unwind;
static int back = 1;                /* the buffer being drawn: the other one is on the screen */
static volatile uint8_t *fb;

/* the game's 0..1 coordinates, scaled so that the screen it draws fills the 160 x 128 LCD: x 0.015..0.96 (the
 * messages to the window's right edge), y 0.07..0.925 (the window's top edge to the panel's foot); the line of red
 * messages and score above the window (y < TEXT_Y) is drawn over the window's top edge instead */
#define SCALE_X 169.0f
#define SCALE_Y 149.0f
#define LEFT_X  0.015f
#define TOP_Y   0.07f
#define TEXT_Y  0.065f
#define TEXT_TOP 0.004f
enum { VIEW_W = FB_W, VIEW_H = FB_H };

/* ---- colours: 0xRRGGBB to a palette entry */
static unsigned long pal_rgb[16];
static int pal_n = 1;
static int colour_of(unsigned long rgb) {
    for (int i = 1; i < pal_n; i++) if (pal_rgb[i] == rgb) return i;
    if (pal_n == 16) {                          /* full: the nearest */
        int best = 1; long bd = 1L << 40;
        for (int i = 1; i < 16; i++) {
            long dr = (long)(rgb >> 16 & 255) - (long)(pal_rgb[i] >> 16 & 255), dg = (long)(rgb >> 8 & 255) - (long)(pal_rgb[i] >> 8 & 255),
                 db = (long)(rgb & 255) - (long)(pal_rgb[i] & 255), d = dr * dr + dg * dg + db * db;
            if (d < bd) { bd = d; best = i; }
        }
        return best;
    }
    pal_rgb[pal_n] = rgb;
    PALETTE[pal_n] = rgb565((unsigned)(rgb >> 16 & 255), (unsigned)(rgb >> 8 & 255), (unsigned)(rgb & 255));
    return pal_n++;
}

/* ---- pixels and lines (Bresenham), clipped to the view */
static inline void plot(int x, int y, int c) {
    if ((unsigned)x >= VIEW_W || (unsigned)y >= VIEW_H) return;
    volatile uint8_t *p = fb + y * (FB_W / 2) + (x >> 1);
    *p = (x & 1) ? (uint8_t)((*p & 0x0f) | c << 4) : (uint8_t)((*p & 0xf0) | c);
}
static void line(int x0, int y0, int x1, int y1, int c) {
    int dx = x1 > x0 ? x1 - x0 : x0 - x1, sx = x0 < x1 ? 1 : -1;
    int dy = y1 > y0 ? y0 - y1 : y1 - y0, sy = y0 < y1 ? 1 : -1;
    int err = dx + dy;
    for (int n = 0; n < 4 * (VIEW_W + VIEW_H); n++) {
        plot(x0, y0, c);
        if (x0 == x1 && y0 == y1) break;
        int e2 = 2 * err;
        if (e2 >= dy) { err += dy; x0 += sx; }
        if (e2 <= dx) { err += dx; y0 += sy; }
    }
}
static int clampi(float v) { return v < -4096 ? -4096 : v > 4096 ? 4096 : (int)v; }

void drawLineRel(float x1, float y1, float x2, float y2, unsigned long drawforeground) {
    if (!drawforeground) return;                /* the iOS port drops background-coloured lines too */
    float top = (y1 < TEXT_Y && y2 < TEXT_Y) ? TEXT_TOP : TOP_Y;
    line(clampi((x1 - LEFT_X) * SCALE_X), clampi((y1 - top) * SCALE_Y), clampi((x2 - LEFT_X) * SCALE_X),
         clampi((y2 - top) * SCALE_Y), colour_of(drawforeground));
}

/* a new frame: draw into the buffer that is not on the screen, cleared */
void resetdraw(void) {
    fb = FB(back);
    volatile uint64_t *w = (volatile uint64_t *)fb;
    for (int i = 0; i < FB_W * FB_H / 16; i++) w[i] = 0;
}
/* show it, once the LCD has started the frame that takes it */
static void show(void) {
    BOARD_SHOW = (uint64_t)back;                /* asked first: a frame starting before the read below takes it */
    uint64_t f = BOARD_SHOW >> 1;
    while ((BOARD_SHOW >> 1) == f) ;
    back ^= 1;
}

void playsound(sound_t s) { (void)s; }         /* the board has no sound */
void sound(char *name, int id) { (void)name; (void)id; }

void myexit(int status) {
    (void)status;
    exited = 1;
    playsound(sgame_end);
    longjmp(unwind, 1);
}

/* the iOS app's Settings defaults (Settings.bundle) and the options its view controller sets */
void loadDefaults(void) {
    opt->copters = 0;
    opt->silent = 1;
    opt->loud = 0;
    opt->trails = 0;
    opt->training = 0;
    opt->mytanks = 4;
    opt->mtanks = 1;
    opt->mlanders = 3;
    opt->mmissiles = 1;
    opt->mblocks = 8;
    opt->linewidth = 1;
    opt->hypersensitivity = 0.5;
}
static void options(void) {
    opt->delay = 5;
    opt->msalvos = -1;
    opt->menemies = 0;
    opt->mobjects = 0;
    opt->estart = 0;
    opt->lstart = 0;
    opt->sstart = 0;
    opt->bstart = 0;
    opt->output = 1;
    opt->scores = 0;
    opt->version = 0;
    opt->help = 0;
    opt->original = 0;
    opt->cursor = 0;
    loadDefaults();
    opt->numleft = opt->mytanks;
}

/* ---- the joystick: held directions as the iOS port's tilt, ramping up while held; a press as a tap */
static float tilt_x, tilt_y;
static unsigned was;
static void joystick_in(void) {
    unsigned js = js_read();
    float tx = (js & JS_LEFT) ? 1.0f : (js & JS_RIGHT) ? -1.0f : 0.0f;   /* the portrait rot() turns tilt x round */
    float ty = (js & JS_UP) ? 1.0f : (js & JS_DOWN) ? -1.0f : 0.0f;
    tilt_x += (tx * 0.6f - tilt_x) * 0.25f;
    tilt_y += (ty * 0.6f - tilt_y) * 0.25f;
    myaccel(tilt_x, tilt_y);
    if ((js & JS_PRESS) && !(was & JS_PRESS)) {
        if (intro) intro = 0;
        else if (!exited) mytouch();
    }
    was = js;
}

int main(void) {
    PALETTE[0] = 0;
    BOARD_LED = 1;
    options();
    init_event();
    rot(1, 0, 0, -1, 0, -0.5);                  /* the iOS port's portrait mapping of tilt to the pointer */
    cbzone_main(0, NULL);
    BOARD_LED = 2;
    for (;;) {
        joystick_in();
        resetdraw();
        if (intro) {
            introscreen();
            drawintro();
        } else if (!exited) {
            if (!setjmp(unwind)) {
                staticscreen();
                cbzone_while();
                msgrefresh();
            }
        } else {                                /* game over: the last picture stays; a press starts again */
            if (js_read() & JS_PRESS) { exited = 0; intro = 1; options(); init_event(); cbzone_main(0, NULL); }
            continue;
        }
        show();
    }
}
