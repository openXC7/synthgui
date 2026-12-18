// GNU Chess on legend64_sonata: play the GNU Chess engine (Fruit 2.1, ../gnuchess/) on the board's LCD with its
// joystick. The cbzone bitstream's third program: the same FPGA, a different RAM image (the project's "image" step).
//
// The stick moves a cursor over the board; a press picks up one of your pieces (its moves are marked) and a press on
// a marked square makes the move. A pawn reaching the far side asks for the piece it becomes. While the engine thinks
// the LEDs run and a press makes it move at once. Holding the press for a second opens the menu: take back a move,
// a new game, or back to the game. The title screen picks your colour and the engine's level.
//
// Copyright (C) 2026 the synthgui authors. Part of a modified GNU Chess: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the
// License, or (at your option) any later version (../gnuchess/COPYING). Pieces, font and screens are this file's own.
#include <cstdio>
#include <cstring>

#include "../sonata.h"
#include "../gnuchess/board.h"
#include "../gnuchess/colour.h"
#include "../gnuchess/fen.h"
#include "../gnuchess/list.h"
#include "../gnuchess/move.h"
#include "../gnuchess/move_do.h"
#include "../gnuchess/move_gen.h"
#include "../gnuchess/piece.h"
#include "../gnuchess/square.h"
#include "port.h"

using namespace engine;

// ---------------------------------------------------------------- the screen
enum { BLACK, WHITE, LIGHT, DARK, LIGHT_HL, DARK_HL, PIECE_DK, YELLOW, GREEN, RED, GREY, CYAN, PANEL, ORANGE };
static const uint8_t Palette[][3] = {
    {0, 0, 0},       {255, 255, 255}, {238, 216, 176}, {176, 128, 86},  {246, 236, 120}, {200, 176, 60},
    {60, 52, 46},    {255, 220, 40},  {60, 210, 80},   {255, 60, 40},   {150, 150, 150}, {90, 210, 255},
    {24, 28, 48},    {255, 150, 30},
};

static volatile uint8_t* fb;
static int back = 1;

static inline void plot(int x, int y, int c) {
    if ((unsigned)x >= FB_W || (unsigned)y >= FB_H) return;
    volatile uint8_t* p = fb + y * (FB_W / 2) + (x >> 1);
    *p = (x & 1) ? (uint8_t)((*p & 0x0f) | c << 4) : (uint8_t)((*p & 0xf0) | c);
}
// a filled rectangle: two pixels a byte where it can
static void rect(int x, int y, int w, int h, int c) {
    if (x < 0) { w += x; x = 0; }
    if (y < 0) { h += y; y = 0; }
    if (x + w > FB_W) w = FB_W - x;
    if (y + h > FB_H) h = FB_H - y;
    if (w <= 0 || h <= 0) return;
    const uint8_t two = (uint8_t)(c | c << 4);
    for (int j = y; j < y + h; j++) {
        int i = x, end = x + w;
        if (i & 1) plot(i++, j, c);
        if (end & 1) plot(--end, j, c);
        volatile uint8_t* p = fb + j * (FB_W / 2) + (i >> 1);
        for (; i < end; i += 2) *p++ = two;
    }
}
static void frame(int x, int y, int w, int h, int c) {
    rect(x, y, w, 1, c); rect(x, y + h - 1, w, 1, c); rect(x, y, 1, h, c); rect(x + w - 1, y, 1, h, c);
}
static void clear(int c) {
    fb = FB(back);
    const uint64_t v = 0x1111111111111111ull * (unsigned)c;
    volatile uint64_t* w = (volatile uint64_t*)fb;
    for (int i = 0; i < FB_W * FB_H / 16; i++) w[i] = v;
}
// the drawn buffer to the LCD from its next frame; the other one is drawn next
static void show() {
    BOARD_SHOW = (uint64_t)back;
    const uint64_t f = BOARD_SHOW >> 1;
    while ((BOARD_SHOW >> 1) == f) ;
    back ^= 1;
}

// a 3x5 font, a row of 3 bits each, top row first
static const struct { char c; uint16_t rows; } Font[] = {
    {'0', 075557}, {'1', 026227}, {'2', 071747}, {'3', 071717}, {'4', 055711}, {'5', 074717}, {'6', 074757},
    {'7', 071111}, {'8', 075757}, {'9', 075717}, {'A', 025755}, {'B', 065656}, {'C', 034443}, {'D', 065556},
    {'E', 074647}, {'F', 074644}, {'G', 034553}, {'H', 055755}, {'I', 072227}, {'J', 011157}, {'K', 055655},
    {'L', 044447}, {'M', 057755}, {'N', 065555}, {'O', 025552}, {'P', 065644}, {'Q', 025573}, {'R', 065655},
    {'S', 034716}, {'T', 072222}, {'U', 055557}, {'V', 055552}, {'W', 055775}, {'X', 055255}, {'Y', 055222},
    {'Z', 071247}, {'-', 000700}, {'+', 002720}, {'.', 000002}, {':', 002020}, {'!', 022202}, {'?', 061202},
    {'/', 011244}, {'=', 007070}, {'#', 057575}, {'>', 042124}, {'<', 012421}, {',', 000024},
};
static void glyph(int x, int y, char ch, int s, int c) {
    if (ch >= 'a' && ch <= 'z') ch = (char)(ch - 32);
    for (const auto& g : Font)
        if (g.c == ch) {
            for (int r = 0; r < 5; r++)
                for (int b = 0; b < 3; b++)
                    if (g.rows >> ((4 - r) * 3 + (2 - b)) & 1) rect(x + b * s, y + r * s, s, s, c);
            return;
        }
}
static void text(int x, int y, const char* t, int s, int c) {
    for (; *t; t++, x += 4 * s) glyph(x, y, *t, s, c);
}
static int text_w(const char* t, int s) { return (int)strlen(t) * 4 * s - s; }
static void centre(int y, const char* t, int s, int c) { text((FB_W - text_w(t, s)) / 2, y, t, s, c); }

// ---------------------------------------------------------------- pieces: 12x12, '#' the outline, 'o' the body
static const char* const Pieces[6][12] = {
    {"            ", "            ", "     ##     ", "    #oo#    ", "    #oo#    ", "     ##     ",
     "    #oo#    ", "    #oo#    ", "   #oooo#   ", "  #oooooo#  ", "  ########  ", "            "},   // pawn
    {"            ", "    ## #    ", "   #oo#o#   ", "  #oooooo#  ", " #oo#ooooo# ", " #oooooooo# ",
     "  ###ooooo# ", "    #ooooo# ", "   #oooooo# ", "  #ooooooo# ", "  ######### ", "            "},   // knight
    {"     ##     ", "    #oo#    ", "   #oo#o#   ", "   #o#oo#   ", "   #oooo#   ", "    #oo#    ",
     "   #oooo#   ", "    #oo#    ", "   #oooo#   ", "  #oooooo#  ", "  ########  ", "            "},   // bishop
    {"            ", "  ## ## ##  ", "  ########  ", "   #oooo#   ", "   #oooo#   ", "   #oooo#   ",
     "   #oooo#   ", "   #oooo#   ", "  #oooooo#  ", " #oooooooo# ", " ########## ", "            "},   // rook
    {"            ", "  #  ##  #  ", " #o##oo##o# ", " #oooooooo# ", "  #oooooo#  ", "  #oooooo#  ",
     "   #oooo#   ", "   #oooo#   ", "  #oooooo#  ", " #oooooooo# ", " ########## ", "            "},   // queen
    {"     ##     ", "   ######   ", "     ##     ", "  ###oo###  ", " #oooooooo# ", " #oooooooo# ",
     "  #oooooo#  ", "   #oooo#   ", "  #oooooo#  ", " #oooooooo# ", " ########## ", "            "},   // king
};
static int piece_kind(int piece) {   // the row of Pieces
    if (PIECE_IS_PAWN(piece)) return 0;
    if (PIECE_IS_KNIGHT(piece)) return 1;
    if (PIECE_IS_BISHOP(piece)) return 2;
    if (PIECE_IS_ROOK(piece)) return 3;
    if (PIECE_IS_QUEEN(piece)) return 4;
    return 5;
}
static void draw_piece(int x, int y, int kind, bool white) {
    for (int r = 0; r < 12; r++)
        for (int c = 0; c < 12; c++) {
            const char p = Pieces[kind][r][c];
            if (p == '#') plot(x + c, y + r, BLACK);
            else if (p == 'o') plot(x + c, y + r, white ? WHITE : PIECE_DK);
        }
}

// ---------------------------------------------------------------- the game
enum { SQ = 14, BX = 8, BY = 2, PX = 123, MaxPlies = 600 };   // squares start on a byte: rect() fills them two pixels a byte
enum { Levels = 5 };
static const struct { const char* name; double seconds; int depth; } Level[Levels] = {
    {"1 EASY", 0, 1}, {"2", 0, 3}, {"3", 2, 0}, {"4", 6, 0}, {"5 HARD", 20, 0},
};

static board_t Game[1];
static uint16_t Hist[MaxPlies];
static int Plies;
static int You = White, Lvl = 2;          // your colour, the engine's level (an index of Level)
static int CurF = 4, CurR = 1;            // the cursor: file and rank, 0..7 from a1
static int Sel = -1;                      // the square picked up (an engine square), or -1
static list_t Moves[1];                   // the side to move's legal moves
static int Last = MoveNone;               // the last move made, shown
static int Promo = -1;                    // choosing a promotion: the index in PromoKinds, -1 not choosing
static int PromoFrom, PromoTo;
static engine_stats Stats;
static bool Thought;                      // Stats are the engine's last move's
static enum { Title, Play, Over } Mode = Title;
static const char* Result = "";
static int Menu = -1;                     // the menu's line chosen, -1 closed
static int TitleRow = 2;

static const int PromoKinds[4] = {MovePromoteQueen, MovePromoteRook, MovePromoteBishop, MovePromoteKnight};

static int sq_of(int f, int r) { return SQUARE_MAKE(FileA + f, Rank1 + r); }
// where a square is drawn: your side at the bottom
static void square_xy(int f, int r, int* x, int* y) {
    if (You == Black) { f = 7 - f; r = 7 - r; }
    *x = BX + f * SQ;
    *y = BY + (7 - r) * SQ;
}
static void move_name(int m, char* s) {   // "E2E4", "E7E8Q"
    move_to_string(m, s, 8);
    for (char* p = s; *p; p++) if (*p >= 'a' && *p <= 'z') *p = (char)(*p - 32);
}

// the history Fruit keeps for repetitions is StackSize long: drop what no repetition can reach (before the last
// capture or pawn move)
static void trim_stack(board_t* b) {
    if (b->sp < StackSize / 2) return;
    memmove(b->stack, b->stack + b->sp - b->ply_nb, (size_t)b->ply_nb * sizeof b->stack[0]);
    b->sp = b->ply_nb;
}
static void play(int m) {
    undo_t u[1];
    move_do(Game, m, u);
    trim_stack(Game);
    if (Plies < MaxPlies) Hist[Plies++] = (uint16_t)m;
    Last = m;
    gen_legal_moves(Moves, Game);
}
// a test build (-DCHESS_TEST=N) starts elsewhere: 1 a pawn about to queen, 2 mate in one for white
#if CHESS_TEST == 1
#define CHESS_START_FEN "8/P6k/8/8/8/8/8/K7 w - - 0 1"
#elif CHESS_TEST == 2
#define CHESS_START_FEN "6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1"
#else
#define CHESS_START_FEN StartFen
#endif
static void new_game() {
    board_from_fen(Game, CHESS_START_FEN);
    Plies = 0; Last = MoveNone; Sel = -1; Promo = -1; Menu = -1; Thought = false;
    gen_legal_moves(Moves, Game);
    engine_new_game();
    CurF = 4; CurR = You == White ? 1 : 6;
}
// back to before your last move (and the engine's answer to it)
static void take_back() {
    int keep = Plies - 1;
    while (keep > 0 && (keep % 2 == 0 ? White : Black) != You) keep--;   // ply keep is yours: undo from there
    if (keep < 0) keep = 0;
    const int n = keep;
    board_from_fen(Game, CHESS_START_FEN);
    Plies = 0; Last = MoveNone;
    for (int i = 0; i < n; i++) play(Hist[i]);
    gen_legal_moves(Moves, Game);
    Sel = -1; Thought = false;
}

static bool insufficient(const board_t* b) {   // kings, and at most one knight or bishop
    int minors = 0;
    for (int sq = 0; sq < SquareNb; sq++) {
        const int p = b->square[sq];
        if (p == PieceNone256 || !SQUARE_IS_OK(sq) || PIECE_IS_KING(p)) continue;
        if (PIECE_IS_PAWN(p) || PIECE_IS_ROOK(p) || PIECE_IS_QUEEN(p)) return false;
        minors++;
    }
    return minors <= 1;
}
static int repetitions(const board_t* b) {   // how often this position was here before, the same side to move
    int n = 0;
    for (int i = 4; i <= b->ply_nb && i <= b->sp; i += 2)
        if (b->stack[b->sp - i] == b->key) n++;
    return n;
}
// the game over? Result says how
static bool game_over() {
    if (LIST_SIZE(Moves) == 0) {
        if (board_is_check(Game)) Result = Game->turn == You ? "GNU WINS" : "YOU WIN!";
        else Result = "STALEMATE";
        return true;
    }
    if (Game->ply_nb >= 100) { Result = "50 MOVES"; return true; }
    if (repetitions(Game) >= 2) { Result = "3 REPEATS"; return true; }
    if (insufficient(Game)) { Result = "NO MATE"; return true; }
    return false;
}

// ---------------------------------------------------------------- drawing
static bool is_target(int sq) {
    if (Sel < 0) return false;
    for (int i = 0; i < LIST_SIZE(Moves); i++)
        if (MOVE_FROM(LIST_MOVE(Moves, i)) == Sel && MOVE_TO(LIST_MOVE(Moves, i)) == sq) return true;
    return false;
}
static void draw_board(bool cursor) {
    const int check_sq = board_is_check(Game) ? KING_POS(Game, Game->turn) : -1;
    for (int r = 0; r < 8; r++)
        for (int f = 0; f < 8; f++) {
            const int sq = sq_of(f, r);
            int x, y;
            square_xy(f, r, &x, &y);
            const bool light = (f + r) & 1;
            const bool hl = Last != MoveNone && (MOVE_FROM(Last) == sq || MOVE_TO(Last) == sq);
            rect(x, y, SQ, SQ, hl ? (light ? LIGHT_HL : DARK_HL) : (light ? LIGHT : DARK));
            if (sq == check_sq) frame(x, y, SQ, SQ, RED), frame(x + 1, y + 1, SQ - 2, SQ - 2, RED);
            const int p = Game->square[sq];
            if (p != PieceNone256) draw_piece(x + 1, y + 1, piece_kind(p), COLOUR_IS_WHITE(PIECE_COLOUR(p)));
            if (is_target(sq)) {
                if (p != PieceNone256) frame(x, y, SQ, SQ, GREEN);
                else rect(x + SQ / 2 - 2, y + SQ / 2 - 2, 4, 4, GREEN);
            }
            if (sq == Sel) frame(x, y, SQ, SQ, GREEN), frame(x + 1, y + 1, SQ - 2, SQ - 2, GREEN);
            if (cursor && f == CurF && r == CurR) frame(x, y, SQ, SQ, YELLOW), frame(x + 1, y + 1, SQ - 2, SQ - 2, YELLOW);
        }
    // files and ranks
    for (int i = 0; i < 8; i++) {
        const int f = You == White ? i : 7 - i;
        char s[2] = {(char)('A' + f), 0};
        text(BX + i * SQ + 6, BY + 8 * SQ + 2, s, 1, GREY);
        s[0] = (char)('1' + (You == White ? 7 - i : i));
        text(2, BY + i * SQ + 5, s, 1, GREY);
    }
}
static void draw_panel(const char* status, int status_colour) {
    rect(PX - 2, 0, FB_W - PX + 2, FB_H, PANEL);
    text(PX, 2, Game->turn == You ? "YOU" : "GNU", 1, Game->turn == White ? WHITE : GREY);
    text(PX + 14, 2, Game->turn == White ? "WHITE" : "BLACK", 1, GREY);
    char s[24];
    snprintf(s, sizeof s, "LEVEL %d", Lvl + 1);
    text(PX, 10, s, 1, CYAN);
    // the last moves, white's numbered
    const int lines = 10;
    int first = Plies - lines;
    if (first < 0) first = 0;
    if (first & 1) first++;
    for (int i = first, y = 20; i < Plies && y < 20 + lines * 7; i++, y += 7) {
        char m[8];
        move_name(Hist[i], m);
        if (i % 2 == 0) snprintf(s, sizeof s, "%d", i / 2 + 1);
        else s[0] = 0;
        text(PX, y, s, 1, GREY);
        text(PX + 13, y, m, 1, i == Plies - 1 ? YELLOW : WHITE);
    }
    if (Thought) {
        if (Stats.value > 20000 || Stats.value < -20000) snprintf(s, sizeof s, "D%d MATE", Stats.depth);
        else snprintf(s, sizeof s, "D%d %+d", Stats.depth, -Stats.value);   // the engine's score, from your side
        text(PX, 94, s, 1, GREY);
    }
    if (status) text(PX, 104, status, 1, status_colour);
    if (Promo >= 0) {   // the pieces a pawn can become, the chosen one framed
        for (int i = 0; i < 4; i++) {
            const int x = PX + (i % 2) * 18, y = 20 + (i / 2) * 18;
            rect(x - 1, y - 1, 14, 14, LIGHT);
            draw_piece(x, y, 4 - i, You == White);   // queen, rook, bishop, knight
            if (i == Promo) frame(x - 2, y - 2, 16, 16, YELLOW);
        }
        text(PX, 60, "BECOMES?", 1, YELLOW);
    }
    if (Menu >= 0) {
        static const char* const Lines[3] = {"TAKE BACK", "NEW GAME", "RESUME"};
        rect(PX - 2, 18, FB_W - PX + 2, 30, PANEL);
        for (int i = 0; i < 3; i++) {   // the chosen line yellow on a bar (the panel has no room for a pointer)
            if (i == Menu) rect(PX - 1, 19 + i * 9, FB_W - PX + 1, 7, GREY);
            text(PX, 20 + i * 9, Lines[i], 1, i == Menu ? YELLOW : WHITE);
        }
    }
}
static void draw_title(unsigned t) {
    clear(PANEL);
    centre(8, "GNU CHESS", 2, WHITE);
    centre(22, "ON LEGEND64", 1, GREY);
    // a few pieces for show
    for (int k = 0; k < 6; k++) draw_piece(32 + k * 16, 34, k, k & 1);
    const char* rows[3] = {You == White ? "PLAY  < WHITE >" : "PLAY  < BLACK >", nullptr, "START"};
    char lv[24];
    snprintf(lv, sizeof lv, "LEVEL < %s >", Level[Lvl].name);
    rows[1] = lv;
    for (int i = 0; i < 3; i++) {
        const int y = 58 + i * 12;
        if (i == TitleRow) text(36, y, ">", 1, (t / 8) & 1 ? YELLOW : ORANGE);
        text(44, y, rows[i], 1, i == TitleRow ? YELLOW : WHITE);
    }
    centre(100, "STICK MOVES, PRESS PICKS", 1, GREY);
    centre(108, "HOLD THE PRESS FOR THE MENU", 1, GREY);
    centre(118, "GNU CHESS 6.2.11: GPL V3", 1, GREY);
}

// ---------------------------------------------------------------- the engine's turn
static unsigned ThinkTick;
static bool think_poll() {   // the LEDs run; a press moves now
    ThinkTick++;
    BOARD_LED = 1u << ((MTIME / (BOARD_HZ / 8)) & 7);
    return (js_read() & JS_PRESS) != 0;
}
// no book (it would not fit): the engine's first move is one of a few sound ones, so games differ. Seeded by when you
// pressed START.
static uint32_t Seed = 1;
static int opening_move() {
    static const char* const AsWhite[] = {"e2e4", "d2d4", "c2c4", "g1f3"};
    static const char* const ToE4[] = {"e7e5", "c7c5", "e7e6", "c7c6"};
    static const char* const ToD4[] = {"d7d5", "g8f6", "e7e6"};
    static const char* const ToOther[] = {"d7d5", "g8f6", "e7e5", "c7c5"};
    const char* const* pick = nullptr;
    int n = 0;
    if (Plies == 0) { pick = AsWhite; n = 4; }
    else if (Plies == 1) {
        char m[8];
        move_to_string(Hist[0], m, sizeof m);
        if (!strcmp(m, "e2e4")) { pick = ToE4; n = 4; }
        else if (!strcmp(m, "d2d4")) { pick = ToD4; n = 3; }
        else { pick = ToOther; n = 4; }
    }
    if (!n) return MoveNone;
    Seed = Seed * 1664525u + 1013904223u;
    const int m = move_from_string(pick[(Seed >> 16) % (uint32_t)n], Game);
    for (int i = 0; i < LIST_SIZE(Moves); i++)
        if (LIST_MOVE(Moves, i) == m) return m;
    return MoveNone;
}
static void engine_move() {
    if (const int m = opening_move(); m != MoveNone) {
        Thought = false;
        play(m);
        return;
    }
    clear(PANEL);
    draw_board(false);
    draw_panel("THINKING", ORANGE);
    show();
    while (js_read() & JS_PRESS) ;   // the press that made your move is not a "move now"
    const int m = engine_think(Game, Level[Lvl].seconds, Level[Lvl].depth, think_poll, &Stats);
    BOARD_LED = 0;
    while (js_read() & JS_PRESS) ;
    Thought = true;
    if (m != MoveNone) play(m);
}

// ---------------------------------------------------------------- your turn
static void try_move(int from, int to) {
    int found = MoveNone;
    for (int i = 0; i < LIST_SIZE(Moves); i++) {
        const int m = LIST_MOVE(Moves, i);
        if (MOVE_FROM(m) == from && MOVE_TO(m) == to) found = m;
    }
    if (found == MoveNone) return;
    if (MOVE_IS_PROMOTE(found)) { Promo = 0; PromoFrom = from; PromoTo = to; return; }
    Sel = -1;
    play(found);
}
static void press_square() {
    const int sq = sq_of(CurF, CurR);
    const int p = Game->square[sq];
    if (Sel >= 0 && is_target(sq)) { try_move(Sel, sq); return; }
    if (p != PieceNone256 && PIECE_COLOUR(p) == You && sq != Sel) { Sel = sq; return; }
    Sel = -1;
}

int main() {
    for (unsigned i = 0; i < sizeof Palette / sizeof Palette[0]; i++)
        PALETTE[i] = rgb565(Palette[i][0], Palette[i][1], Palette[i][2]);
    engine_start();
    unsigned was = 0, t = 0;
    uint64_t held_since = 0;
    bool menu_from_hold = false;
    for (;;) {
        const unsigned js = js_read(), pressed = js & ~was, released = ~js & was;
        was = js;
        t++;
        const bool held = (js & JS_PRESS) && held_since && MTIME - held_since > BOARD_HZ;
        if (pressed & JS_PRESS) held_since = MTIME;
        if (!(js & JS_PRESS)) held_since = 0;
        if (Mode == Title) {
            if (pressed & JS_UP) TitleRow = (TitleRow + 2) % 3;
            if (pressed & JS_DOWN) TitleRow = (TitleRow + 1) % 3;
            if (pressed & (JS_LEFT | JS_RIGHT)) {
                const int d = pressed & JS_LEFT ? -1 : 1;
                if (TitleRow == 0) You = You == White ? Black : White;
                if (TitleRow == 1) Lvl = (Lvl + Levels + d) % Levels;
            }
            if (released & JS_PRESS && TitleRow == 2) { Seed ^= (uint32_t)MTIME; new_game(); Mode = Play; }
            else if (released & JS_PRESS) TitleRow = 2;
            draw_title(t);
            BOARD_LED = 0;
            show();
            continue;
        }
        if (Mode == Play && Game->turn != You && Menu < 0) {
            if (game_over()) { Mode = Over; continue; }
            engine_move();
            was = js_read();
            continue;
        }
        if (Mode == Play && game_over()) Mode = Over;
        if (Mode == Over) {
            clear(PANEL);
            draw_board(false);
            draw_panel(Result, (t / 16) & 1 ? YELLOW : ORANGE);
            text(PX, 114, "PRESS", 1, GREY);
            if (pressed & JS_PRESS) Mode = Title;
            show();
            continue;
        }
        // your move: the menu, a promotion, or the board
        if (Menu >= 0) {
            if (pressed & JS_UP) Menu = (Menu + 2) % 3;
            if (pressed & JS_DOWN) Menu = (Menu + 1) % 3;
            if (released & JS_PRESS) {
                if (menu_from_hold) menu_from_hold = false;   // the hold that opened it
                else {
                    if (Menu == 0) take_back();
                    if (Menu == 1) Mode = Title;
                    Menu = -1;
                }
            }
        } else if (held && Promo < 0) {
            Menu = 0; menu_from_hold = true; Sel = -1;
        } else if (Promo >= 0) {
            if (pressed & (JS_LEFT | JS_RIGHT)) Promo ^= 1;   // two by two: queen rook / bishop knight
            if (pressed & (JS_UP | JS_DOWN)) Promo ^= 2;
            if (released & JS_PRESS) {
                for (int i = 0; i < LIST_SIZE(Moves); i++) {
                    const int m = LIST_MOVE(Moves, i);
                    if (MOVE_FROM(m) == PromoFrom && MOVE_TO(m) == PromoTo && (m & 0xF000) == PromoKinds[Promo]) {
                        Promo = -1; Sel = -1;
                        play(m);
                        break;
                    }
                }
            }
        } else {
            const int dir = You == White ? 1 : -1;   // the stick moves on the screen, whichever way the board is turned
            if (pressed & JS_UP) CurR = (CurR + dir + 8) % 8;
            if (pressed & JS_DOWN) CurR = (CurR - dir + 8) % 8;
            if (pressed & JS_RIGHT) CurF = (CurF + dir + 8) % 8;
            if (pressed & JS_LEFT) CurF = (CurF - dir + 8) % 8;
            if (released & JS_PRESS) press_square();
        }
        clear(PANEL);
        draw_board(Menu < 0 && Promo < 0);
        const char* status = Menu >= 0 ? "MENU" : Game->turn != You ? "THINKING" : board_is_check(Game) ? "CHECK!" : "YOUR MOVE";
        draw_panel(status, Menu >= 0 ? CYAN : Game->turn != You ? ORANGE : board_is_check(Game) ? RED : GREEN);
        BOARD_LED = 0;
        show();
    }
}
