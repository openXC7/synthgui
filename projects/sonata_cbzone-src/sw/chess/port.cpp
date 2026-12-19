// GNU Chess on legend64_sonata: the engine's platform (posix.cpp, protocol.cpp, book.cpp and main.cpp of GNU Chess,
// which this replaces) and the calls the board's program makes (port.h).
//
// Copyright (C) 2026 the synthgui authors. Part of a modified GNU Chess: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the
// License, or (at your option) any later version (../gnuchess/COPYING).
#include "port.h"

#include <cstdarg>
#include <cstdio>
#include <cstring>

#include "../sonata.h"
#include "../gnuchess/attack.h"
#include "../gnuchess/board.h"
#include "../gnuchess/book.h"
#include "../gnuchess/hash.h"
#include "../gnuchess/material.h"
#include "../gnuchess/move_do.h"
#include "../gnuchess/option.h"
#include "../gnuchess/pawn.h"
#include "../gnuchess/piece.h"
#include "../gnuchess/posix.h"
#include "../gnuchess/protocol.h"
#include "../gnuchess/pst.h"
#include "../gnuchess/random.h"
#include "../gnuchess/eval.h"
#include "../gnuchess/search.h"
#include "../gnuchess/square.h"
#include "../gnuchess/trans.h"
#include "../gnuchess/util.h"
#include "../gnuchess/value.h"
#include "../gnuchess/vector.h"

bool engine_verbose = false;
static bool (*Poll)() = nullptr;

namespace engine {

// posix.cpp: no input but the joystick (event() asks the program), and time from the core's timer
bool input_available() { return false; }
double now_real() { return double(MTIME) / double(BOARD_HZ); }
double now_cpu() { return now_real(); }

// protocol.cpp: the search's progress lines, and its call every thousand or so positions
void send(const char format[], ...) {
    if (!engine_verbose) return;
    va_list ap;
    va_start(ap, format);
    vfprintf(stdout, format, ap);
    va_end(ap);
    putchar('\n');
}
void get(char string[], int size) { if (size > 0) string[0] = 0; }
void loop() {}
void event() {
    if (Poll && Poll()) SearchInfo->stop = true;
}

// book.cpp: no book (option OwnBook is off)
void book_init() {}
void book_open(const char[]) {}
void book_close() {}
int book_move(board_t*) { return MoveNone; }

}  // namespace engine

using namespace engine;

void engine_start() {
    // main.cpp's early initialisation, then protocol.cpp's late one
    option_init();
    square_init();
    piece_init();
    pawn_init_bit();
    value_init();
    vector_init();
    attack_init();
    move_do_init();
    random_init();
    hash_init();
    trans_init(Trans);
    trans_alloc(Trans);
    pawn_init();
    pawn_alloc();
    material_init();
    material_alloc();
    pst_init();
    eval_init();
}

void engine_new_game() {
    trans_clear(Trans);
    pawn_clear();
    material_clear();
}

int engine_think(const board_t* board, double seconds, int depth, bool (*poll)(), engine_stats* stats) {
    search_clear();
    board_copy(SearchInput->board, board);
    SearchInput->infinite = false;
    SearchInput->depth_is_limited = depth > 0;
    SearchInput->depth_limit = depth;
    // as protocol.cpp's "go movetime": the soft limit well past the hard one, so a ply is not cut short early
    SearchInput->time_is_limited = seconds > 0;
    SearchInput->time_limit_1 = seconds * 5.0;
    SearchInput->time_limit_2 = seconds;
    Poll = poll;
    search();
    Poll = nullptr;
    search_update_current();
    if (stats) {
        stats->depth = SearchBest->depth;
        stats->value = SearchBest->value;
        stats->nodes = SearchCurrent->node_nb;
        stats->seconds = SearchCurrent->time;
    }
    return SearchBest->move;
}

// <ctype.h>, which sw/libc has not (gnuchess/shim/ctype.h declares them)
extern "C" {
int isdigit(int c) { return c >= '0' && c <= '9'; }
int isupper(int c) { return c >= 'A' && c <= 'Z'; }
int islower(int c) { return c >= 'a' && c <= 'z'; }
int isalpha(int c) { return isupper(c) || islower(c); }
int isalnum(int c) { return isalpha(c) || isdigit(c); }
int isspace(int c) { return c == ' ' || (c >= '\t' && c <= '\r'); }
int tolower(int c) { return isupper(c) ? c + 32 : c; }
int toupper(int c) { return islower(c) ? c - 32 : c; }
}
