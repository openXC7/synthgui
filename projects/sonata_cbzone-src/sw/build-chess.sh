#!/bin/sh
# Build GNU Chess for legend64_sonata: build-chess.sh [chess|chess_test] -> ../chess.hex (the game) or ../chess_test.hex
# (the engine checked and timed, printing to the UART). DEBUG=1: chess_debug.hex, the game printing to the UART.
# The engine is C++ (gnuchess/, GNU Chess 6.2.11's, with the changes marked "sonata:"); it needs no C++ library.
set -e
cd "$(dirname "$0")"
what=${1:-chess}
name=$what; defs=
[ "${DEBUG:-0}" = 1 ] && { name=${what}_debug; defs=-DSONATA_UART; }
[ "$what" = chess_test ] && defs=-DSONATA_UART
name=${NAME:-$name}   # NAME, OPT: another name and optimisation (-O2 by default: a fifth faster than -Os, 9 KB more)
CXX=${CXX:-riscv64-elf-g++}
obj=build/$name/obj
mkdir -p "$obj"
CXXFLAGS="-march=rv64imafdc -mabi=lp64d -mcmodel=medany ${OPT:--O2} -fno-math-errno -ffreestanding -fno-builtin-printf \
  -ffunction-sections -fdata-sections -fno-exceptions -fno-rtti -fno-threadsafe-statics -fno-asynchronous-unwind-tables \
  -fno-use-cxa-atexit -w -Ignuchess/shim -Ilibc/include -I. $defs ${EXTRA:-}"   # EXTRA: more flags (a test build's -DCHESS_START_FEN=...)
main=chess/chess.cpp
[ "$what" = chess_test ] && main=chess/test.cpp
objs=
for f in gnuchess/*.cpp chess/port.cpp $main; do
  o=$obj/$(basename "$f" .cpp).o
  $CXX $CXXFLAGS -c "$f" -o "$o"
  objs="$objs $o"
done
SRCS="$objs libc/libc.c libc/libm.c libc/setjmp.S" \
CFLAGS_EXTRA="-std=gnu99 -w -Ilibc/include $defs" \
./build.sh "$name"
