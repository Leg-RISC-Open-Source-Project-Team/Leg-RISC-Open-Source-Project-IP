/*
 * link.ld
 * ARMv7-A High-Half Linux Kernel (0xC0000000 -> PA 0x10000000) +
 * User-Space /init ELF Payload (0x00400000 -> PA 0x10080000)
 */
OUTPUT_FORMAT("elf32-littlearm")
OUTPUT_ARCH(arm)
ENTRY(_vectors_start)

VIRT_OFFSET = 0xB0000000;

PHDRS
{
    kernel PT_LOAD FLAGS(7);
    user   PT_LOAD FLAGS(7);
}

SECTIONS
{
    /* High-Half Kernel Virtual Space: VA 0xC000_0000 @ PA 0x1000_0000 */
    . = 0xC0000000;

    .text : AT(0x10000000)
    {
        _vectors_start = .;
        KEEP(*(.vectors))
        *(.head.text)
        *(.text .text.*)
        *(.rodata .rodata.*)
        . = ALIGN(16);
    } :kernel

    .data : AT(LOADADDR(.text) + SIZEOF(.text))
    {
        *(.data .data.*)
        . = ALIGN(16);
    } :kernel

    .bss (NOLOAD) :
    {
        __bss_start = .;
        *(.bss .bss.* COMMON)
        . = ALIGN(16);
        __bss_end = .;
    } :kernel

    /* User-Space /init Virtual Space: VA 0x0040_0000 @ PA 0x1008_0000 */
    . = 0x00400000;
    .user_init : AT(0x10080000)
    {
        __user_init_start = .;
        KEEP(*(.user_entry))
        KEEP(*(.user_text))
        KEEP(*(.user_rodata))
        . = ALIGN(16);
        __user_init_end = .;
    } :user

    /DISCARD/ :
    {
        *(.ARM.exidx* .ARM.extab* .comment .note*)
    }
}
