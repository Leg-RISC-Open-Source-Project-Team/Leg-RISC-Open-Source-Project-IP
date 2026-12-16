ENTRY(Reset_Handler)
MEMORY {
    ROM  (rx)  : ORIGIN = 0x00000000, LENGTH = 16K
    SRAM (rwx) : ORIGIN = 0x20000000, LENGTH = 24K
}
SECTIONS {
    .text : { KEEP(*(.isr_vector)) *(.text*) *(.rodata*) . = ALIGN(4); } > ROM
    .bss  : {
        . = ORIGIN(SRAM) + 0x200; /* Reserve 0x20000100..0x200001FF for relocated SRAM VTOR table! */
        . = ALIGN(4);
        _sbss = .;
        *(.bss*) *(COMMON)
        . = ALIGN(4);
        _ebss = .;
    } > SRAM
}
