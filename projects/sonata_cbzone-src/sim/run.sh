#!/bin/sh
# run.sh PROGRAM [CYCLES]: simulate legend64_sonata running ../PROGRAM.hex with Verilator
set -e
cd "$(dirname "$0")"
L=../../legend64_vc707-src
prog=${1:-test}; cycles=${2:-20000}
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style --top-module tb -j 0 \
  -DRAM_HEX="\"../$prog.hex\"" -DCYCLES=$cycles -DTRACE=${TRACE:-0} ${PRESS_AT:+-DPRESS_AT=$PRESS_AT} -DSONATA_UART ${FRAMESTATS:+-DFRAMESTATS} ${DONE_LEDS:+-DDONE_LEDS=$DONE_LEDS} ${PROFILE:+-DPROFILE=$PROFILE} ${NAV_SCRIPT:+-DNAV_SCRIPT="\"$NAV_SCRIPT\""} -I$L --Mdir obj-$prog -o sim \
  ../../../xc7/cells_sim.v tb.sv ../legend64_sonata.sv $L/legend64.sv $L/legend64_rvc.sv $L/legend64_fpu.sv \
  $L/legend_ram.sv $L/legend_uart16550.sv ../../sonata-lib/sonata_board.v ../../sonata-lib/lcd_stream.v \
  ../../sonata-lib/lcd_init_rom.v > build-$prog.log 2>&1 || { tail -30 build-$prog.log; exit 1; }
./obj-$prog/sim
