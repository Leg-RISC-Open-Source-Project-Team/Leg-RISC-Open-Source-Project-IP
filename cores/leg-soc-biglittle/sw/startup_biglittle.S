    .syntax unified
    .cpu cortex-a7
    .fpu vfpv3-d16
    .arm

    .section .vectors, "ax", %progbits
    .global _Reset_Vectors
_Reset_Vectors:
    b       Reset_Handler
    b       Fault_Handler
    b       SVC_Handler
    b       Fault_Handler
    b       Fault_Handler
    nop
    b       IRQ_Entry
    b       Fault_Handler

    .section .text.boot, "ax", %progbits
Reset_Handler:
    mrc     p15, 0, r4, c0, c0, 5
    and     r4, r4, #3

    cps     #0x12
    ldr     r0, =0x2000F800
    sub     r0, r0, r4, lsl #11
    mov     sp, r0

    cps     #0x13
    ldr     r0, =0x2000E800
    sub     r0, r0, r4, lsl #11
    mov     sp, r0

    cmp     r4, #0
    bne     secondary_entry

    ldr     r0, =_sbss
    ldr     r1, =_ebss
    mov     r2, #0
1:  cmp     r0, r1
    bhs     2f
    str     r2, [r0], #4
    b       1b
2:  bl      big_core0_main
3:  wfi
    b       3b

secondary_entry:
    bl      little_core1_main
4:  wfi
    b       4b

SVC_Handler:
    movs    pc, lr

IRQ_Entry:
    sub     lr, lr, #4
    stmfd   sp!, {r0-r3, r12, lr}
    bl      het_smp_irq_handler
    ldmfd   sp!, {r0-r3, r12, pc}^

Fault_Handler:
    ldr     r0, =0x40000000
    ldr     r1, =0xFA11DEAD
    str     r1, [r0]
5:  b       5b
