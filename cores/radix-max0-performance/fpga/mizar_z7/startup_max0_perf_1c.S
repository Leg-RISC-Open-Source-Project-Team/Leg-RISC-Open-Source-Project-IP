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
    .global Reset_Handler
Reset_Handler:
    mrc     p15, 0, r4, c0, c0, 5
    and     r4, r4, #3

    cps     #0x12
    ldr     r0, =0x20008000
    sub     r0, r0, r4, lsl #11
    mov     sp, r0

    cps     #0x13
    ldr     r0, =0x20007800
    sub     r0, r0, r4, lsl #11
    mov     sp, r0

    /* Enable CP10/CP11 VFPv3-D16 */
    mrc     p15, 0, r0, c1, c0, 2
    orr     r0, r0, #(0xF << 20)
    mcr     p15, 0, r0, c1, c0, 2
    isb
    mov     r0, #0x40000000
    vmsr    fpexc, r0

    ldr     r0, =_sbss
    ldr     r1, =_ebss
    mov     r2, #0
1:  cmp     r0, r1
    bhs     2f
    str     r2, [r0], #4
    b       1b
2:  bl      cpu0_perf_main
3:  wfi
    b       3b

SVC_Handler:
    movs    pc, lr

IRQ_Entry:
    sub     lr, lr, #4
    stmfd   sp!, {r0-r3, r12, lr}
    bl      max0_perf_irq_dispatch
    ldmfd   sp!, {r0-r3, r12, pc}^

Fault_Handler:
    ldr     r0, =0x40000000
    ldr     r1, =0xFA11DEAD
    str     r1, [r0]
4:  b       4b
