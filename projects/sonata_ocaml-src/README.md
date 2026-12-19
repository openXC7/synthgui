# OCaml on the Sonata board

`sonata_ocaml` runs OCaml on the lowRISC Sonata board with no CPU and no operating system: the FPGA holds an
OCaml 4.14 bytecode processor, which runs the program's bytecode straight from block RAM, and a double-precision
FPU for its floats.  The demo (`sw/demo.ml`) is a menu of three, chosen with the joystick:

- **HELLO**: text on the screen through `print_string` (the processor's `caml_ml_output_char` draws on the LCD),
  with a few sums timed: Fibonacci, a sieve, lists, a square root and a series for pi.
- **LIFE**: Conway's Game of Life on a 40 x 32 torus, about 27 generations a second; up reseeds it, the LEDs count
  the generations.
- **MANDELBROT**: in doubles on the FPU, about 6 s for the screen; up and down zoom, left and right pan.

A press goes back to the menu.

## What is here

| | |
|---|---|
| `ocaml_sonata.sv` | the design: the processor, the FPU, the program's two ROMs and the loader, a double-buffered 160 x 128 framebuffer of 4-bit pixels and its palette, the LCD, a drawing engine (plot, rectangle, character, and the console), the joystick, the LEDs and a millisecond timer.  The I/O space is described at its head |
| `vm/` | the processor, `ocaml4142_vm_rtl.sv` with its two headers, from the bytecode repository (branch `synthesis`, commit 4bc167f), unchanged |
| `fpu/` | the FPU from the same commit (`fpga/fpu-rtl`): `fpu_hardfloat.v` and `recode64.v`, and `hardfloat.v`, Berkeley HardFloat's cores as Rocket generates them (BSD licence, The Regents of the University of California: see github.com/ucb-bar/berkeley-hardfloat) |
| `sw/demo.ml` | the demo, compiled with `-nopervasives`: everything it uses is declared at its head |
| `sw/mlc.ml` | the mini-ML compiler, typed with the joystick (below) |
| `sw/build.sh` | a program as the two ROMs, `ocaml_code.hex` and `ocaml_data.hex` |
| `sw/mkimage.ml` | the tool that lays a bytecode executable out as those ROMs, from the bytecode repository's `tools/bc2image.ml` |
| `sim/` | Verilator simulation with a scripted joystick and screenshots (`run.sh`, `tb.sv`) |
| `top.xdc` | the pins, as `sonata_cbzone`'s |

## A program of your own

    sw/build.sh myprog.ml        # needs OCaml 4.14.2 (OCAMLC, OCAMLRUN; default /usr/local/bin)

writes `ocaml_code.hex` and `ocaml_data.hex` here.  The processor runs 4.14.2's bytecode, so the compiler must be
that version; programs are compiled with `-nopervasives` against the 4.14.2 runtime's primitive table with
`vm_io_read` and `vm_io_write` appended, which is the numbering the processor uses.  It implements the primitives
the demo uses and a few more (arrays, bytes, strings, `caml_make_vect`, the float arithmetic and comparisons; no
`caml_gt_float` or `caml_ge_float`, so compare with `<.` the other way round), and 31-bit integers.

The ROMs begin with their own sizes, so a new program needs no new synthesis or place and route: once the design is
routed, the project's image step puts the two files into the block RAMs and the bitstream and UF2 follow, in a few
seconds.  Room: 8K words of bytecode, 2K words of constants and globals (the demo uses 2.5K and 0.3K), a heap of
16K words in two halves and a stack of 8K words.

## The mini-ML compiler

`projects/sonata_mlc.json` is a second build of the same design that runs the bytecode repository's mini-ML compiler
(`io/comp.ml`) on the board.  A phrase typed on an on-screen keyboard is compiled, when RETURN is pressed, to bytecode
beside the compiler's own code, run, and its type and value shown on the 9-line terminal above the keyboard:

    # let rec fib n = if n < 2 then n else fib (n-1) + fib (n-2)
    val fib : int -> int = <fun>
    # fib 20
    - : int = 6765

`sw/mlc.ml` is `comp.ml` without its network, RAM disk, files and image building, with the UART replaced by the LCD
terminal and the keyboard as its main loop; the parser, type inference, pattern matching and code generator are
unchanged.  It does not compile itself here: the whole compiler is 56K words of code and compiling itself needs a heap of 256K words, the VC707's
memory.  The keyboard has two pages, letters and symbols, and ML's words (`let`, `rec`, `fun`, `->`, `match`, `::`,
...), and LAST types the previous line again.  A push moves the highlight, a press types the key.

The build differs in its parameters only: `CODE_RAM` makes the code memory writable from the I/O space (0x200000 up, a
byte per address, and the program's length at 0x100c, as in the ethmin core), 36K words of it in two memories of
32K and 4K; one frame buffer (`FB_DOUBLE` 0); 4K words of constants, globals and stack.  It takes 72 of the 75
RAMB36.  The compiler is 34,231 words, which leaves 2.6K words for what it compiles (it never reclaims code).

    NAME=mlc SPLIT=32768 sw/build.sh sw/mlc.ml         # mlc_code.hex, mlc_code_hi.hex, mlc_data.hex

Simulated with `DUT_PARAMS` set to the project's parameters (see `sim/run.sh`); `sim/mlc1.nav` and `sim/mlc2.nav`
type the examples above.

## Simulation

    sim/run.sh                                  # the demo for 2M cycles; end.ppm is the screen
    NAV_SCRIPT=life.nav sim/run.sh ocaml 30000000

A script line is `CYCLE nav HEX` (the joystick, active low: 1f nothing, 1b press, 0f up, 1e down, 1d left,
17 right) or `CYCLE shot N` (the screen as `shotN.ppm`).  The program reads the stick once a frame (about 740,000
cycles), so hold a push for longer than that.  What it prints appears on the console too.  The simulation runs about
2 million cycles a second, 12 times slower than the board.

## Resources

On the xc7a50t: about 22,000 LUTs, 47 RAMB36 and 22 DSP48E1, at 25 MHz (synthesis estimates 79 MHz).  The compiler
build: 72 RAMB36, 25 MHz with timing met (43 MHz after place and route).
