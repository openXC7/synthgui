/* Starfall: a fixed shooter for legend64_sonata, the second program for the cbzone hardware (the same bitstream, a
 * different RAM image: see lanes.sh and the project's "image" step).  Waves of raiders sweep side to side and step
 * down; the stick moves the cannon, a press fires (one shot in the air) and starts a game.  Three shields wear away
 * where they are hit.  The LEDs show the cannons left.  Sprites and font are this file's own.
 *
 * Drawn a frame at a time into the buffer that is not on the screen, then shown at the LCD's next frame (~30 a
 * second), as cbzone does.  build.sh starfall -> ../starfall.hex. */
#include "sonata.h"

enum { BLACK, WHITE, GREEN, RED, CYAN, MAGENTA, YELLOW, ORANGE, GREY, DKGREEN };

static volatile uint8_t *fb;
static int back = 1;

/* ---- pixels */
static inline void plot(int x, int y, int c) {
    if ((unsigned)x >= FB_W || (unsigned)y >= FB_H) return;
    volatile uint8_t *p = fb + y * (FB_W / 2) + (x >> 1);
    *p = (x & 1) ? (uint8_t)((*p & 0x0f) | c << 4) : (uint8_t)((*p & 0xf0) | c);
}
static void rect(int x, int y, int w, int h, int c) {
    for (int j = 0; j < h; j++) for (int i = 0; i < w; i++) plot(x + i, y + j, c);
}
static void clear(void) {
    fb = FB(back);
    volatile uint64_t *w = (volatile uint64_t *)fb;
    for (int i = 0; i < FB_W * FB_H / 16; i++) w[i] = 0;
}
static void show(void) {
    BOARD_SHOW = (uint64_t)back;
    uint64_t f = BOARD_SHOW >> 1;
    while ((BOARD_SHOW >> 1) == f) ;
    back ^= 1;
}

/* ---- a 3x5 font: digits and the letters the screens use, a row of 3 bits each, top row first */
static const struct { char c; uint16_t rows; } font[] = {
    {'0', 075557}, {'1', 026227}, {'2', 071747}, {'3', 071717}, {'4', 055711}, {'5', 074717}, {'6', 074757},
    {'7', 071111}, {'8', 075757}, {'9', 075717}, {'A', 025755}, {'C', 034443}, {'E', 074647}, {'F', 074644},
    {'G', 034553}, {'I', 072227}, {'L', 044447}, {'M', 057755}, {'O', 025552}, {'P', 065644}, {'R', 065655},
    {'S', 034716}, {'T', 072222}, {'V', 055552}, {'W', 055775}, {'N', 065555}, {'U', 055557}, {'H', 055755},
    {'K', 055655}, {'Y', 055222}, {'D', 065556}, {'B', 065656},
};
static void glyph(int x, int y, char ch, int s, int c) {
    for (unsigned k = 0; k < sizeof font / sizeof font[0]; k++)
        if (font[k].c == ch) {
            for (int r = 0; r < 5; r++)
                for (int b = 0; b < 3; b++)
                    if (font[k].rows >> ((4 - r) * 3 + (2 - b)) & 1) rect(x + b * s, y + r * s, s, s, c);
            return;
        }
}
static void text(int x, int y, const char *t, int s, int c) {
    for (; *t; t++, x += 4 * s) glyph(x, y, *t, s, c);
}
static int text_w(const char *t, int s) { int n = 0; while (t[n]) n++; return n * 4 * s - s; }
static void number(int x, int y, unsigned v, int digits, int c) {
    char b[12];
    for (int i = digits - 1; i >= 0; i--) { b[i] = (char)('0' + v % 10); v /= 10; }
    b[digits] = 0;
    text(x, y, b, 1, c);
}

/* ---- sprites: 8 wide, a byte a row (bit 7 the left), two frames each */
static const uint8_t raider[3][2][6] = {
    {{0x18, 0x7e, 0xdb, 0xff, 0x5a, 0x81}, {0x18, 0x7e, 0xdb, 0xff, 0x24, 0x42}},  /* the top rows: a lantern */
    {{0x42, 0x24, 0x7e, 0xdb, 0x7e, 0xa5}, {0x42, 0xa5, 0x7e, 0xdb, 0x7e, 0x24}},  /* the middle: a beetle */
    {{0x3c, 0x7e, 0x99, 0xff, 0x66, 0xc3}, {0x3c, 0x7e, 0x99, 0xff, 0x66, 0x3c}},  /* the bottom: a jelly */
};
static const uint8_t burst[6] = {0x91, 0x4a, 0x24, 0x24, 0x4a, 0x91};
static const uint16_t cannon[5] = {0x0400, 0x0e00, 0x0e00, 0x7fc0, 0xffe0};  /* 11 wide, bit 15 the left */
static const uint16_t saucer[4] = {0x0ff0, 0x3ffc, 0x6db6, 0xfffe};         /* 15 wide */
static void sprite8(int x, int y, const uint8_t *rows, int h, int c) {
    for (int r = 0; r < h; r++)
        for (int b = 0; b < 8; b++) if (rows[r] >> (7 - b) & 1) plot(x + b, y + r, c);
}
static void sprite16(int x, int y, const uint16_t *rows, int h, int c) {
    for (int r = 0; r < h; r++)
        for (int b = 0; b < 16; b++) if (rows[r] >> (15 - b) & 1) plot(x + b, y + r, c);
}

/* ---- the game */
enum { COLS = 8, ROWS = 4, SPX = 14, SPY = 10, BOMBS = 4, SHIELDS = 3, SH_W = 16, SH_H = 8, SH_Y = 98,
       CAN_Y = 116, TOP_Y = 12 };
static const int row_kind[ROWS] = {0, 1, 1, 2};
static const int row_colour[ROWS] = {MAGENTA, CYAN, CYAN, YELLOW};
static const int row_points[ROWS] = {30, 20, 20, 10};

static uint8_t alive[ROWS][COLS], boom[ROWS][COLS];
static int fx, fy, fdir, ftimer, fframe, left;              /* formation: position, direction, pace, raiders left */
static int px, lives, wave, dead;                           /* cannon */
static int sx, sy, shot;                                    /* the cannon's shot */
static struct { int x, y, on; } bomb[BOMBS];
static uint8_t shield[SHIELDS][SH_H][SH_W];
static int ux, udir, uon, uboom, ubonus;                    /* the saucer */
static unsigned score, best;
static uint32_t seed = 0x2545f491;

static uint32_t rnd(void) { seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5; return seed; }
static int shield_x(int i) { return 20 + i * 48; }

static void new_wave(void) {
    for (int r = 0; r < ROWS; r++) for (int c = 0; c < COLS; c++) { alive[r][c] = 1; boom[r][c] = 0; }
    left = ROWS * COLS;
    fx = 18; fy = TOP_Y + 6 + (wave < 4 ? wave : 4) * 4; fdir = 1; ftimer = 0; fframe = 0;
    for (int i = 0; i < BOMBS; i++) bomb[i].on = 0;
    shot = 0; uon = 0;
}
static void new_game(void) {
    score = 0; lives = 3; wave = 0; px = 74; dead = 0;
    for (int i = 0; i < SHIELDS; i++)
        for (int y = 0; y < SH_H; y++)
            for (int x = 0; x < SH_W; x++)    /* an arch: the corners and a notch underneath cut away */
                shield[i][y][x] = !((y < 2 && (x < 2 - y || x > SH_W - 3 + y)) || (y > 4 && x > 4 && x < SH_W - 5));
    new_wave();
}

/* a hit on a shield at (x, y): wears a few pixels round it away; 1 if there was shield there */
static int hit_shield(int x, int y) {
    for (int i = 0; i < SHIELDS; i++) {
        int lx = x - shield_x(i), ly = y - SH_Y;
        if (lx < 0 || lx >= SH_W || ly < 0 || ly >= SH_H || !shield[i][ly][lx]) continue;
        for (int dy = -1; dy <= 1; dy++)
            for (int dx = -1; dx <= 1; dx++) {
                int a = lx + dx, b = ly + dy;
                if (a >= 0 && a < SH_W && b >= 0 && b < SH_H && (dx == 0 || dy == 0 || (rnd() & 1))) shield[i][b][a] = 0;
            }
        return 1;
    }
    return 0;
}

static void step(unsigned js, unsigned pressed) {
    if (dead) { if (--dead == 0 && lives == 0) lives = -1; return; }
    /* the cannon and its shot */
    if ((js & JS_LEFT) && px > 2) px -= 2;
    if ((js & JS_RIGHT) && px < FB_W - 13) px += 2;
    if ((pressed & JS_PRESS) && !shot) { shot = 1; sx = px + 5; sy = CAN_Y - 3; }
    if (shot) {
        sy -= 4;
        if (sy < TOP_Y) shot = 0;
        else if (hit_shield(sx, sy) || hit_shield(sx, sy + 2)) shot = 0;
        else if (uon && sy < TOP_Y + 6 && sx >= ux && sx < ux + 15) {
            shot = 0; uon = 0; uboom = 20; ubonus = 50 * (1 + rnd() % 3); score += ubonus;
        } else
            for (int r = 0; r < ROWS && shot; r++)
                for (int c = 0; c < COLS && shot; c++) {
                    int ex = fx + c * SPX, ey = fy + r * SPY;
                    if (alive[r][c] && sx >= ex && sx < ex + 8 && sy < ey + 6 && sy + 3 > ey) {
                        alive[r][c] = 0; boom[r][c] = 8; shot = 0; left--; score += row_points[r];
                    }
                }
    }
    for (int r = 0; r < ROWS; r++) for (int c = 0; c < COLS; c++) if (boom[r][c]) boom[r][c]--;
    /* the formation: a step each `pace` frames, quicker as it thins */
    int pace = 2 + left * 3 / 4 - wave;
    if (pace < 1) pace = 1;
    if (++ftimer >= pace) {
        ftimer = 0; fframe ^= 1;
        int lo = COLS, hi = -1, low = -1;
        for (int r = 0; r < ROWS; r++)
            for (int c = 0; c < COLS; c++)
                if (alive[r][c]) { if (c < lo) lo = c; if (c > hi) hi = c; if (r > low) low = r; }
        int nx = fx + fdir * 2;
        if (nx + lo * SPX < 2 || nx + hi * SPX + 8 > FB_W - 2) { fy += 4; fdir = -fdir; } else fx = nx;
        if (low >= 0 && fy + low * SPY + 6 >= SH_Y) {          /* down to the shields: the planet is lost */
            for (int i = 0; i < SHIELDS; i++) for (int y = 0; y < SH_H; y++) for (int x = 0; x < SH_W; x++) shield[i][y][x] = 0;
            if (fy + low * SPY + 6 >= CAN_Y) { lives = 0; dead = 45; }
        }
    }
    if (left == 0) { wave++; new_wave(); return; }
    /* bombs: from the lowest raider of a random column */
    if ((int)(rnd() % 100) < 4 + wave * 2) {
        int c = rnd() % COLS;
        for (int r = ROWS - 1; r >= 0; r--)
            if (alive[r][c]) {
                for (int i = 0; i < BOMBS; i++)
                    if (!bomb[i].on) { bomb[i].on = 1; bomb[i].x = fx + c * SPX + 3; bomb[i].y = fy + r * SPY + 6; break; }
                break;
            }
    }
    for (int i = 0; i < BOMBS; i++) {
        if (!bomb[i].on) continue;
        bomb[i].y += 2;
        if (bomb[i].y > FB_H) bomb[i].on = 0;
        else if (hit_shield(bomb[i].x, bomb[i].y + 3)) bomb[i].on = 0;
        else if (shot && bomb[i].x >= sx - 1 && bomb[i].x <= sx + 1 && bomb[i].y + 4 >= sy && bomb[i].y <= sy + 3) {
            bomb[i].on = 0; shot = 0;
        } else if (bomb[i].y + 4 >= CAN_Y && bomb[i].y < CAN_Y + 5 && bomb[i].x >= px && bomb[i].x < px + 11) {
            bomb[i].on = 0; lives--; dead = 45;
            for (int k = 0; k < BOMBS; k++) bomb[k].on = 0;
        }
    }
    /* the saucer, now and then, across the top */
    if (!uon && (rnd() % 600) == 0) { uon = 1; udir = (rnd() & 1) ? 1 : -1; ux = udir > 0 ? -15 : FB_W; }
    if (uon) { ux += udir; if (ux < -16 || ux > FB_W) uon = 0; }
    if (uboom) uboom--;
    if (score > best) best = score;
}

static void draw_game(void) {
    text(1, 1, "SCORE", 1, WHITE); number(23, 1, score, 5, WHITE);
    text(64, 1, "WAVE", 1, GREY); number(81, 1, wave + 1, 2, GREY);
    text(104, 1, "HI", 1, GREY); number(113, 1, best, 5, GREY);
    rect(0, 8, FB_W, 1, DKGREEN);
    if (uon) sprite16(ux, TOP_Y, saucer, 4, RED);
    if (uboom) number(ux < 0 ? 0 : ux > FB_W - 12 ? FB_W - 12 : ux, TOP_Y, ubonus, 3, RED);
    for (int r = 0; r < ROWS; r++)
        for (int c = 0; c < COLS; c++) {
            int x = fx + c * SPX, y = fy + r * SPY;
            if (alive[r][c]) sprite8(x, y, raider[row_kind[r]][fframe], 6, row_colour[r]);
            else if (boom[r][c]) sprite8(x, y, burst, 6, ORANGE);
        }
    for (int i = 0; i < SHIELDS; i++)
        for (int y = 0; y < SH_H; y++)
            for (int x = 0; x < SH_W; x++) if (shield[i][y][x]) plot(shield_x(i) + x, SH_Y + y, GREEN);
    if (shot) rect(sx, sy, 1, 3, WHITE);
    for (int i = 0; i < BOMBS; i++)
        if (bomb[i].on) { int z = (bomb[i].y >> 1) & 1; plot(bomb[i].x + z, bomb[i].y, RED); plot(bomb[i].x + 1 - z, bomb[i].y + 1, RED);
                          plot(bomb[i].x + z, bomb[i].y + 2, RED); plot(bomb[i].x + 1 - z, bomb[i].y + 3, RED); }
    if (!dead || (dead & 4)) sprite16(px, CAN_Y, cannon, 5, dead ? ORANGE : GREEN);
    rect(0, FB_H - 4, FB_W, 1, DKGREEN);
    for (int i = 0; i < lives - 1; i++) rect(2 + i * 6, FB_H - 2, 4, 1, GREEN);
}

static void draw_title(int t) {
    const char *name = "STARFALL";
    text((FB_W - text_w(name, 3)) / 2, 18, name, 3, YELLOW);
    for (int k = 0; k < 3; k++) sprite8(44 + k * 28, 46, raider[k][(t >> 4) & 1], 6, row_colour[k == 0 ? 0 : k == 1 ? 1 : 3]);
    text(36, 58, "30", 1, MAGENTA); text(64, 58, "20", 1, CYAN); text(92, 58, "10", 1, YELLOW);
    if (t & 16) text((FB_W - text_w("PRESS TO START", 1)) / 2, 80, "PRESS TO START", 1, WHITE);
    text((FB_W - text_w("STICK MOVES  PRESS FIRES", 1)) / 2, 96, "STICK MOVES  PRESS FIRES", 1, GREY);
    if (best) { text(52, 112, "HI", 1, GREY); number(64, 112, best, 5, GREY); }
}

int main(void) {
    static const uint8_t pal[][3] = {{0, 0, 0}, {255, 255, 255}, {60, 230, 60}, {255, 60, 40}, {60, 220, 255},
                                     {240, 80, 240}, {255, 230, 40}, {255, 150, 30}, {140, 140, 140}, {20, 90, 20}};
    for (unsigned i = 0; i < sizeof pal / sizeof pal[0]; i++) PALETTE[i] = rgb565(pal[i][0], pal[i][1], pal[i][2]);
    int playing = 0, over = 0;
    unsigned was = 0, t = 0;
    for (;;) {
        unsigned js = js_read(), pressed = js & ~was;
        was = js; t++;
        seed += (uint32_t)MTIME | 1;
        clear();
        if (!playing) {
            draw_title(t);
            if (pressed & JS_PRESS) { new_game(); playing = 1; over = 0; }
            BOARD_LED = 0;
        } else {
            if (lives >= 0) step(js, pressed);
            draw_game();
            if (lives < 0 || (lives == 0 && !dead)) {
                if (!over) over = 60;
                text((FB_W - text_w("GAME OVER", 2)) / 2, 54, "GAME OVER", 2, RED);
                if (over > 1) over--;
                else if (pressed & JS_PRESS) playing = 0;
            }
            BOARD_LED = lives > 0 ? (1u << lives) - 1 : 0;
        }
        show();
    }
}
