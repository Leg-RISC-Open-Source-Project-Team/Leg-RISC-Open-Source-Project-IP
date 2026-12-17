ENTRY(_Reset_Vectors)
MEMORY {
    ROM  (rx)  : ORIGIN = 0x00000000, LENGTH = 32K
    SRAM (rwx) : ORIGIN = 0x20006000, LENGTH = 40K
}
SECTIONS {
    .text : { KEEP(*(.vectors)) *(.text.boot) *(.text*) *(.rodata*) . = ALIGN(4); } > ROM
    .bss  : { . = ALIGN(4); _sbss = .; *(.bss*) *(COMMON) . = ALIGN(4); _ebss = .; } > SRAM
}
