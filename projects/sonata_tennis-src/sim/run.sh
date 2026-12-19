#!/bin/sh
# run.sh [CYCLES]: simulate tennis with Verilator; NAV_SCRIPT=file drives the joystick and takes screenshots (tb.sv).
set -e
cd "$(dirname "$0")"
cycles=${1:-5000000}
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style --top-module tb -j 0 -DCYCLES=$cycles \
  ${NAV_SCRIPT:+-DNAV_SCRIPT="\"$NAV_SCRIPT\""} --Mdir obj -o sim \
  ../../../xc7/cells_sim.v tb.sv ../tennis.v ../../sonata-lib/sonata_board.v ../../sonata-lib/lcd_stream.v \
  ../../sonata-lib/lcd_init_rom.v > build.log 2>&1 || { grep -m20 -E "%Error" build.log; exit 1; }
./obj/sim
