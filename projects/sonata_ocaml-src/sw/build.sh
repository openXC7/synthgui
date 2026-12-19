#!/bin/sh
# build.sh [program.ml] : an OCaml program as the Sonata design's two ROMs, ../ocaml_code.hex and ../ocaml_data.hex
# (default demo.ml).  Needs OCaml 4.14.2 -- the processor runs 4.14's bytecode -- as $OCAMLC and $OCAMLRUN
# (default /usr/local/bin/ocamlc and ocamlrun).  Work files go to $BUILD (default ./build, ignored by git).
#
# The program is compiled with -nopervasives against the 4.14.2 runtime's primitive table with vm_io_read and
# vm_io_write appended, which is the numbering the processor's C_CALL arms use.  NAME=x writes x_code.hex and
# x_data.hex in place of ocaml_*.  SPLIT=n divides the code (below).
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
OCAMLC=${OCAMLC:-/usr/local/bin/ocamlc}
OCAMLRUN=${OCAMLRUN:-/usr/local/bin/ocamlrun}
BUILD=${BUILD:-$HERE/build}
NAME=${NAME:-ocaml}
PROG=${1:-$HERE/demo.ml}
case "$PROG" in /*) ;; *) PROG=$(pwd)/$PROG ;; esac
mkdir -p "$BUILD"

v=$("$OCAMLC" -version)
[ "$v" = 4.14.2 ] || { echo "build.sh: $OCAMLC is OCaml $v; the processor runs 4.14.2's bytecode" >&2; exit 1; }

{ "$OCAMLRUN" -p; printf 'vm_io_read\nvm_io_write\n'; } > "$BUILD/vm.prims"
base=$(basename "$PROG" .ml)
cp "$PROG" "$BUILD/$base.ml"
(cd "$BUILD" && "$OCAMLC" -nopervasives -use-prims vm.prims "$base.ml" -o "$base.bc")

[ "$BUILD/mkimage" -nt "$HERE/mkimage.ml" ] || (cd "$BUILD" && cp "$HERE/mkimage.ml" . && "$OCAMLC" mkimage.ml -o mkimage)
"$OCAMLRUN" "$BUILD/mkimage" "$BUILD/$base.bc" "$HERE/../${NAME}_code.hex" "$HERE/../${NAME}_data.hex"
# SPLIT=n: the code as two files, the first n words in NAME_code.hex and the rest in NAME_code_hi.hex (the design's
# CODE_RAM build holds its code in two memories)
if [ -n "$SPLIT" ]; then
  c="$HERE/../${NAME}_code.hex"
  tail -n +$((SPLIT + 1)) "$c" > "$HERE/../${NAME}_code_hi.hex"
  [ -s "$HERE/../${NAME}_code_hi.hex" ] || echo 00000000 > "$HERE/../${NAME}_code_hi.hex"
  head -n "$SPLIT" "$c" > "$c.tmp" && mv "$c.tmp" "$c"
fi
