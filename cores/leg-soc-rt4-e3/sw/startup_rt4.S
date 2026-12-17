    .syntax unified
    .cpu cortex-r4
    .arm

    .section .vectors, "ax", %progbits
    .global _Reset_Vectors
_Reset_Vectors:
    b       Reset_Handler
    b       Fault_Handler
    b       Fault_Handler
    b       Fault_Handler
    b       Fault_Handler
    nop
    b       Fault_Handler
    b       FIQ_Entry

    .section .text.boot, "ax", %progbits
Reset_Handler:
    cps     #0x11               /* MODE_FIQ */
    ldr     sp, =0x20002000
    cps     #0x13               /* MODE_SVC */
    ldr     sp, =0x20001800
    ldr     r0, =_sbss
    ldr     r1, =_ebss
    mov     r2, #0
1:  cmp     r0, r1
    bhs     2f
    str     r2, [r0], #4
    b       1b
2:  bl      rt4_realtime_main
3:  b       3b

FIQ_Entry:
    sub     lr, lr, #4
    stmfd   sp!, {r0-r3, r12, lr}
    bl      rt4_fiq_handler
    ldmfd   sp!, {r0-r3, r12, pc}^

Fault_Handler:
    ldr     r0, =0x30002040
    ldr     r1, =0xFA110004
    str     r1, [r0]
4:  b       4b
