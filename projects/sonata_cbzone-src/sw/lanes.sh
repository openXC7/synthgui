#!/bin/sh
# lanes.sh PROGRAM.hex OUTDIR: split a program image (64-bit words, as build.sh writes it) into the eight byte lanes
# the synthesis made of the RAM (u_ram.mem_lane0_inst .. mem_lane7_inst), OUTDIR/lane0.hex .. lane7.hex, one byte a
# line as $readmemh reads it: what synthgui --tool bram-init --rom u_ram.mem_laneN_inst=OUTDIR/laneN.hex puts into a
# routed design, so that another program needs only the bitstream step, not a place and route.
set -e
[ $# -eq 2 ] || { echo "usage: $0 PROGRAM.hex OUTDIR" >&2; exit 2; }
mkdir -p "$2"
awk -v out="$2" '
  NF { w = tolower($1); while (length(w) < 16) w = "0" w
       for (k = 0; k < 8; k++) print substr(w, 15 - 2 * k, 2) > (out "/lane" k ".hex") }
' "$1"
