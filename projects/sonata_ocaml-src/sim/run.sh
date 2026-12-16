#!/bin/sh
# run.sh [NAME] [CYCLES]: simulate ocaml_sonata running ../NAME_code.hex and ../NAME_data.hex (default ocaml, the
# demo) with Verilator.  NAV_SCRIPT=file drives the joystick and takes screenshots (tb.sv); SHOW_LEDS=1 reports
# the LEDs as they change.  DUT_PARAMS="..." overrides the design's parameters (projects/sonata_mlc.json gives those
# of the compiler build); TEXT_ECHO=1 prints what a program draws on its terminal rows.
set -e
cd "$(dirname "$0")"
name=${1:-ocaml}; cycles=${2:-2000000}
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN -Wno-BLKANDNBLK --top-module tb -j 0 -DSYNTHESIS \
  -DCODE_HEX="\"../${name}_code.hex\"" -DDATA_HEX="\"../${name}_data.hex\"" -DCYCLES=$cycles -DSHOW_LEDS=${SHOW_LEDS:-0} \
  ${NAV_SCRIPT:+-DNAV_SCRIPT="\"$NAV_SCRIPT\""} ${DUT_PARAMS:+-DDUT_PARAMS="$DUT_PARAMS"} ${TEXT_ECHO:+-DTEXT_ECHO} -I../vm --Mdir obj-$name -o sim \
  ../../../xc7/cells_sim.v tb.sv ../ocaml_sonata.sv ../vm/ocaml4142_vm_rtl.sv ../fpu/fpu_hardfloat.v ../fpu/recode64.v \
  ../fpu/hardfloat.v ../../sonata-lib/sonata_board.v ../../sonata-lib/lcd_stream.v ../../sonata-lib/lcd_init_rom.v \
  ../../sonata-lib/lcd_font.v > build-$name.log 2>&1 || { grep -m20 -E "%Error" build-$name.log; tail -5 build-$name.log; exit 1; }
./obj-$name/sim
