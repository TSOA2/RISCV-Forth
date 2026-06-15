OUTPUT_ARCH("riscv")
ENTRY(_start)

SECTIONS {
    . = 0x80000000;

    .text : {
        kernel/entry.o(_start)
        *(.text .text.*)
    }

    .data : {
        . = ALIGN(16);
        *(.data .data.*)
        *(.sdata .sdata.*)
    }

    .rodata : {
        . = ALIGN(16);
        *(.rodata .rodata.*)
        *(.srodata .srodata.*)
    }

    .bss : {
        . = ALIGN(16);
        *(.bss .bss.*)
        *(.sbss .sbss.*)
    }

    DSTACK = . + 0x2000000;
    RSTACK = . + 0x4000000;
    DSTART = . + 0x6000000;
}
