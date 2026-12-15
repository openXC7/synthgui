#!/bin/sh
# Build cbzone for legend64_sonata: ../cbzone.hex (and with DEBUG=1, ../cbzone_debug.hex, printing to the UART).
set -e
cd "$(dirname "$0")"
G=cbzone
name=cbzone; extra=
[ "${DEBUG:-0}" = 1 ] && { name=cbzone_debug; extra=-DSONATA_UART; }
SRCS="cbzone.c libc/libc.c libc/libm.c libc/setjmp.S $(ls $G/*.c | tr '\n' ' ')" \
CFLAGS_EXTRA="-std=gnu99 -w -fno-strict-aliasing -Wno-error=incompatible-pointer-types -Wno-error=int-conversion -Wno-error=implicit-function-declaration -Wno-error=implicit-int -Wno-error=return-mismatch -Wno-error=declaration-missing-parameter-type -Ilibc/include -I$G -Iinclude $extra" \
./build.sh "$name"
