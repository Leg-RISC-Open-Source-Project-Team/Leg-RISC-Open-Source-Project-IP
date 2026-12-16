ENTRY(_Reset_Vectors)
MEMORY {
    ROM  (rx)  : ORIGIN = 0x00000000, LENGTH = 32K
    SRAM (rwx) : ORIGIN = 0x20000000, LENGTH = 64K
}
SECTIONS {
    .text : { KEEP(*(.vectors)) *(.text.boot) *(.text*) *(.rodata*) . = ALIGN(4); } > ROM
    /* Reserve 0x20000000..0x20004FFF for L1 (16KB) & L2 (1KB) VMSAv6/v7 Page Tables & Coherent Alias Arena! */
    .bss  : {
        . = ORIGIN(SRAM) + 0x5000;
        . = ALIGN(8);
        _sbss = .;
        *(.bss*) *(COMMON)
        . = ALIGN(8);
        _ebss = .;
    } > SRAM
}
