ENTRY(Reset_Handler)
MEMORY { ROM (rx) : ORIGIN = 0x00000000, LENGTH = 2K  SRAM (rwx) : ORIGIN = 0x20000000, LENGTH = 2K }
SECTIONS {
    .text : { KEEP(*(.isr_vector)) *(.text*) *(.rodata*) . = ALIGN(4); } > ROM
    .bss  : { . = ORIGIN(SRAM) + 0x200; . = ALIGN(4); _sbss = .; *(.bss*) *(COMMON) . = ALIGN(4); _ebss = .; } > SRAM
}
