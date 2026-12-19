// chess_test: the GNU Chess engine on legend64_sonata, checked and timed (sim/run.sh chess_test, or the debug
// bitstream's UART). Move generation against the known perft counts, a fixed-depth search's speed, the stack used.
#include <cstdio>
#include <cstring>

#include "../sonata.h"
#include "../gnuchess/board.h"
#include "../gnuchess/fen.h"
#include "../gnuchess/list.h"
#include "../gnuchess/move.h"
#include "../gnuchess/move_do.h"
#include "../gnuchess/move_gen.h"
#include "port.h"

using namespace engine;

extern "C" char _stack_top[];
extern "C" void* malloc(unsigned long);

static long long perft(board_t* b, int depth) {
    list_t list[1];
    gen_legal_moves(list, b);
    if (depth == 1) return LIST_SIZE(list);
    long long n = 0;
    for (int i = 0; i < LIST_SIZE(list); i++) {
        undo_t undo[1];
        const int m = LIST_MOVE(list, i);
        move_do(b, m, undo);
        n += perft(b, depth - 1);
        move_undo(b, m, undo);
    }
    return n;
}

static board_t B[1];

static void check(const char* name, const char* fen, int depth, long long want) {
    board_from_fen(B, fen);
    const uint64_t t0 = MTIME;
    const long long got = perft(B, depth);
    const uint64_t c = MTIME - t0;
    printf("perft %s %d: %lld %s (%llu cycles)\n", name, depth, got, got == want ? "ok" : "WRONG", (unsigned long long)c);
}

static void bench(const char* name, const char* fen, int depth) {
    board_from_fen(B, fen);
    engine_stats s;
    const uint64_t t0 = MTIME;
    const int m = engine_think(B, 0, depth, nullptr, &s);
    const uint64_t c = MTIME - t0;
    char ms[8];
    move_to_string(m, ms, sizeof ms);
    printf("search %s depth %d: %s value %d, %lld nodes, %llu cycles, %llu cycles a node\n", name, s.depth, ms, s.value,
           s.nodes, (unsigned long long)c, (unsigned long long)(s.nodes ? c / (uint64_t)s.nodes : 0));
}

int main() {
    // paint the free memory, between the heap's end and the stack, to see how deep the stack goes
    // (as integers: comparing pointers into different objects is undefined, and -O2 made an endless loop of it)
    char here;
    const uintptr_t hi_a = (uintptr_t)&here - 512;
    engine_start();
    char* const lo = (char*)malloc(16);
    for (uintptr_t a = (uintptr_t)lo; a < hi_a; a++) *(volatile char*)a = (char)0xA5;
    printf("chess_test: heap ends 0x%lx, stack top 0x%lx\n", (unsigned long)lo, (unsigned long)_stack_top);

    const char* kiwi = "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1";
    check("start", StartFen, 1, 20);
    check("start", StartFen, 2, 400);
    check("start", StartFen, 3, 8902);
    check("kiwipete", kiwi, 1, 48);
    check("kiwipete", kiwi, 2, 2039);
    check("endgame", "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1", 3, 2812);

    bench("start", StartFen, 4);
    bench("start", StartFen, 6);
    bench("kiwipete", kiwi, 3);

    uintptr_t a = (uintptr_t)lo;
    while (a < hi_a && *(volatile char*)a == (char)0xA5) a++;
    char* p = (char*)a;
    printf("chess_test: stack used down to 0x%lx: %ld bytes free below it\n", (unsigned long)p, (long)(p - lo));
    printf("chess_test: done\n");
    BOARD_LED = 0x5A;
    for (;;) ;
}
