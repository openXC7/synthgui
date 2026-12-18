// The GNU Chess engine (Fruit 2.1, ../gnuchess/) on legend64_sonata: what the board's programs call in place of the
// UCI protocol loop. port.cpp has the engine's platform functions (time, input, the book) and these.
#pragma once

namespace engine { struct board_t; }

// once, before anything else: the engine's tables, then its hash tables on the heap
void engine_start();
// a new game: forget what the last one's searches learnt
void engine_new_game();

// the best move for the side to move (MoveNone if it has none), thinking for at most seconds (0: no limit) and
// depth plies (0: no limit). poll, when given, runs every thousand or so positions; when it returns true the
// search ends with the best move so far (after the first ply, which always completes).
struct engine_stats { int depth, value; long long nodes; double seconds; };
int engine_think(const engine::board_t* board, double seconds, int depth, bool (*poll)(), engine_stats* stats);

// the engine's "info" lines to the UART (the debug build's printf), off by default
extern bool engine_verbose;
