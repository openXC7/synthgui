# start-up for legend64 on the Sonata (legend64_sonata.sv): a stack, the FPU on, .bss cleared, then main()
    .section .text.init, "ax"
    .globl _start
_start:
    la      sp, _stack_top
    .option push
    .option norelax
    la      gp, __global_pointer$
    .option pop
    li      t0, 0x6000              # mstatus.FS = dirty: the floating-point unit on
    csrs    mstatus, t0
    csrwi   fcsr, 0
    la      a0, _bss_start
    la      a1, _bss_end
1:  bgeu    a0, a1, 2f
    sd      zero, 0(a0)
    addi    a0, a0, 8
    j       1b
2:  call    main
3:  j       3b
