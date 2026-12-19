#!/bin/sh
# Build a program for legend64_sonata and write it as the RAM's contents: build.sh NAME (sw/NAME.c and the rest)
# -> ../NAME.hex, one 64-bit word a line for $readmemh. Needs riscv64-elf-gcc (Homebrew's has no C library: the
# program brings its own). The .hex files are committed, so the FPGA flow does not need the compiler.
set -e
cd "$(dirname "$0")"
name=${1:-cbzone}
CC=${CC:-riscv64-elf-gcc}
out=build/$name
mkdir -p "$out"
CFLAGS="-march=rv64imafdc -mabi=lp64d -mcmodel=medany -Os -fno-math-errno -ffreestanding -fno-builtin-printf -ffunction-sections -fdata-sections -I. $CFLAGS_EXTRA"
srcs="crt0.S ${SRCS:-$name.c}"
$CC $CFLAGS -nostdlib -nostartfiles -Wl,--gc-sections -T link.ld -o "$out/$name.elf" $srcs -lgcc
riscv64-elf-size "$out/$name.elf"
riscv64-elf-objcopy -O binary "$out/$name.elf" "$out/$name.bin"
od -An -v -tx8 "$out/$name.bin" | tr -s ' \n' '\n\n' | sed '/^$/d' > "../$name.hex"
echo "../$name.hex: $(wc -l < ../$name.hex | tr -d ' ') words"
