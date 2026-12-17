ENTRY(_Reset_Vectors)
MEMORY {
    ROM  (rx)  : ORIGIN = 0x00000000, LENGTH = 16K
    SRAM (rwx) : ORIGIN = 0x20008000, LENGTH = 24K
}
SECTIONS {
    .text : { KEEP(*(.vectors)) *(.text*) *(.rodata*) } > ROM
    .data : { *(.data*) } > SRAM AT > ROM
    .bss (NOLOAD) : {
        . = ALIGN(16);
        _sbss = .;
        *(.bss*) *(COMMON)
        _ebss = .;
    } > SRAM
}
