    .syntax unified
    .cpu cortex-m3
    .thumb

    .section .isr_vector, "a", %progbits
    .global _e3_vectors
_e3_vectors:
    .word   0x20002000
    .word   Reset_Handler + 1
    .word   Default_Handler + 1
    .word   Default_Handler + 1
    .word   Default_Handler + 1
    .word   Default_Handler + 1
    .word   Default_Handler + 1
    .word   0, 0, 0, 0
    .word   Default_Handler + 1
    .word   Default_Handler + 1
    .word   0
    .word   Default_Handler + 1
    .word   Default_Handler + 1
    .word   E3_IRQ0_Handler + 1

    .section .text.boot, "ax", %progbits
    .global Reset_Handler
    .thumb_func
Reset_Handler:
    ldr     r0, =_sbss
    ldr     r1, =_ebss
    movs    r2, #0
1:  cmp     r0, r1
    bhs     2f
    str     r2, [r0], #4
    b       1b
2:  bl      e3_housekeeping_main
3:  b       3b

    .global E3_IRQ0_Handler
    .thumb_func
E3_IRQ0_Handler:
    push    {lr}
    bl      e3_doorbell_isr
    pop     {pc}

    .thumb_func
Default_Handler:
    ldr     r0, =0x30002040
    ldr     r1, =0xFA110003
    str     r1, [r0]
4:  b       4b
