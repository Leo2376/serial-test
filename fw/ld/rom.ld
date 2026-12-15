/* serial-test bare-metal / FreeRTOS firmware linker script.
 *  ROM  16 KB  @ 0x6000_0000 (XIP, also reset vector)
 *  DATA 16 KB  @ 0x6005_0000 (scratch BRAM: .data, .bss, stack)
 *  DDR  256 MB @ 0x4000_0000 (heap, task stacks, test region)
 */
OUTPUT_ARCH(riscv)
ENTRY(_start)

MEMORY
{
    ROM   (rx)  : ORIGIN = 0x60000000, LENGTH = 16K
    BRAM  (rwx) : ORIGIN = 0x60050000, LENGTH = 64K
    DDR   (rwx) : ORIGIN = 0x40000000, LENGTH = 256M
}

SECTIONS
{
    .text : {
        KEEP(*(.text.start))
        *(.text .text.*)
        . = ALIGN(4);
        *(.rodata .rodata.*)
        . = ALIGN(4);
    } > ROM

    /* initialized data: VMA in BRAM, LMA in ROM */
    .data : {
        . = ALIGN(4);
        __data_start = .;
        *(.data .data.*)
        *(.sdata .sdata.*)
        . = ALIGN(4);
        __data_end = .;
    } > BRAM AT > ROM
    __data_load_start = LOADADDR(.data);

    .bss (NOLOAD) : {
        . = ALIGN(4);
        __bss_start = .;
        *(.bss .bss.*)
        *(.sbss .sbss.*)
        *(COMMON)
        . = ALIGN(4);
        __bss_end = .;
    } > BRAM

    /* main stack in BRAM (4K), then FreeRTOS heap also in BRAM */
    .stack (NOLOAD) : {
        . = ALIGN(16);
        __stack_bottom = .;
        . = __stack_bottom + 4K;
        __stack_top = .;
    } > BRAM

    /* FreeRTOS heap and task stacks go to DDR */
    .freertos_heap (NOLOAD) : {
        . = ALIGN(16);
        __freertos_heap_start = .;
        KEEP(*(.freertos_heap))
        . = ALIGN(16);
        __freertos_heap_end = .;
    } > DDR

    __global_pointer$ = __data_start + 0x800;

    /DISCARD/ : { *(.eh_frame) *(.eh_frame_hdr) *(.comment) *(.riscv.attributes) }
}
