# serial-test bare-metal startup: boot from ROM (XIP), stack in BRAM,
# zero .bss, copy .data from ROM, jump to main
    .section .text.start, "ax", @progbits
    .globl _start
_start:
    # global pointer (norelax, or this la itself becomes gp-relative)
.option push
.option norelax
    la   gp, __global_pointer$
.option pop
    la   sp, __stack_top
    # zero bss
    la   t0, __bss_start
    la   t1, __bss_end
1:  bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:  # copy .data from ROM
    la   t0, __data_load_start
    la   t1, __data_start
    la   t2, __data_end
3:  bgeu t1, t2, 4f
    lw   t3, 0(t0)
    sw   t3, 0(t1)
    addi t0, t0, 4
    addi t1, t1, 4
    j    3b
4:  call main
5:  j 5b

    .globl _trap_vector
    .align 2
_trap_vector:
    # minimal trap handler: read mcause and park (loops forever)
    csrr t0, mcause
6:  wfi
    j 6b
