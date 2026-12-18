# GNU Chess on the Sonata board

The GNU Chess engine (6.2.11's, which is Fruit 2.1) playing on the Sonata's LCD, with the joystick: the third program
for the cbzone FPGA design (legend64, RV64GC, with 256 KB of block RAM), after cbzone and Starfall. The engine is in
`../gnuchess/`, as GNU Chess has it but for the changes `../gnuchess/README.sonata` lists. The board, pieces, font and
screens are `chess.cpp`'s own.

## Playing

- **Title screen:** up and down pick a line; left and right change your colour (white or black) and the level; a press
  on START begins.
- **Your move:** the stick moves the yellow cursor. A press on one of your pieces picks it up and marks where it can go
  (a dot, or a green frame round a piece it takes); a press on a marked square moves it there. A press anywhere else
  puts it down. Castling is the king's two-square move.
- **Promotion:** a pawn reaching the far side shows queen, rook, bishop and knight; the stick picks, a press confirms.
- **The engine's move:** the LEDs run while it thinks; a press makes it move at once with the best it has found.
- **Menu:** hold the press for a second: TAKE BACK (your last move and the engine's answer), NEW GAME (back to the
  title), RESUME.
- **The end:** checkmate, stalemate, the fifty-move rule, a position repeated three times, or too little left to mate
  ends the game; a press goes back to the title.

The panel shows whose move it is, the level, the last moves, the engine's search depth and its score from your side
(in hundredths of a pawn), and CHECK!. Levels:

| Level | The engine thinks |
|---|---|
| 1 EASY | one ply |
| 2 | three plies |
| 3 | 2 seconds |
| 4 | 6 seconds |
| 5 HARD | 20 seconds |

The engine searches about 4,000 positions a second at 25 MHz (6,000 cycles a position, built with -O2): 5 or 6 plies
in the opening at level 3. Half the time goes on evaluating positions.

## Building

`../build-chess.sh` makes `../../chess.hex` (needs Homebrew's `riscv64-elf-gcc`, which has `g++` and no C or C++
library: the program brings its own, `../libc`). The `.hex` is committed, so the FPGA flow does not need the compiler.

- `../build-chess.sh chess_test` makes `chess_test.hex`, which checks the engine's move generation against the known
  perft counts, times two searches and measures the stack, printing to the UART: `cd ../../sim; DONE_LEDS="8'h5a"
  ./run.sh chess_test 1500000000`.
- `DEBUG=1 ../build-chess.sh` makes `chess_debug.hex`, the game with the UART (for the debug bitstream).
- `NAME=... EXTRA=-DCHESS_TEST=1` (or 2): a build that starts from a test position (a pawn about to queen; mate in
  one), for the simulation's joystick scripts (`sim/tb.sv`, `NAV_SCRIPT`).

## On the board

The project `sonata_chess` is `sonata_cbzone` with `"program": "{srcdir}/chess.hex"`, in the same work folder: once
`sonata_cbzone` has been placed and routed, Run all in `sonata_chess` only puts the program into the routed design's
block RAMs (the image step), makes the bitstream and the UF2 (a couple of seconds). Its synthesis and place and route
steps are there for a work folder that has none yet, and left out of Run all until ticked.

## Memory

| | |
|---|---|
| code | 71 KB |
| data (the engine's tables, two board copies, the game) | 74 KB |
| heap: transposition table, pawn and material hash | 32 + 16 + 4 KB |
| stack (the deepest seen: 24 KB, at depth 6) | 62 KB left for it |

## License

GNU Chess is free software under the GNU General Public License, version 3 or later; so is this port, `chess.cpp`
and `port.cpp` included (`../gnuchess/COPYING`).
