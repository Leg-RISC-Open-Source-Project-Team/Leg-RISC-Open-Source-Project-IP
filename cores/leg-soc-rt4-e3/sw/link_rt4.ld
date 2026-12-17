ENTRY(_Reset_Vectors)
MEMORY {
    ITCM (rx)  : ORIGIN = 0x00000000, LENGTH = 8K
    DTCM (rwx) : ORIGIN = 0x20000000, LENGTH = 8K
}
SECTIONS {
    .text : { KEEP(*(.vectors)) *(.text*) *(.rodata*) } > ITCM
    .bss (NOLOAD) : { _sbss = .; *(.bss*) *(COMMON) _ebss = .; } > DTCM
}
