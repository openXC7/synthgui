/* legend64_sonata: one block RAM (256 KiB) at 0x8000_0000 for code, data, heap and stack */
OUTPUT_ARCH(riscv)
ENTRY(_start)
MEMORY { RAM (rwx) : ORIGIN = 0x80000000, LENGTH = 256K }
SECTIONS {
    .text : { *(.text.init) *(.text .text.*) } > RAM
    .rodata : { *(.rodata .rodata.* .srodata .srodata.*) } > RAM
    .data : { . = ALIGN(8); *(.data .data.*) __global_pointer$ = . + 0x800; *(.sdata .sdata.*) } > RAM
    .bss (NOLOAD) : { . = ALIGN(8); _bss_start = .; *(.sbss .sbss.*) *(.bss .bss.*) *(COMMON) . = ALIGN(8); _bss_end = .; } > RAM
    _heap_start = .;
    _stack_top = ORIGIN(RAM) + LENGTH(RAM);
}
