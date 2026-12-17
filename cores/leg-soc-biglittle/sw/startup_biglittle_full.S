    .syntax unified
    .cpu cortex-a7
    .fpu vfp
    .arm

    .section .vectors, "ax", %progbits
    .global _Reset_Vectors
_Reset_Vectors:
    b       Reset_Handler
    b       Fault_Handler
    b       SVC_Handler
    b       Fault_Handler
    b       Data_Abort_Entry
    nop
    b       IRQ_Entry
    b       Fault_Handler

    .section .text.boot, "ax", %progbits
Reset_Handler:
    mrc     p15, 0, r4, c0, c0, 5
    and     r4, r4, #3

    /* Per-CPU stacks: ABT, IRQ, SVC (512B each -> 4 CPUs fit cleanly in top 8KB of 64KB SRAM) */
    cps     #0x17               /* MODE_ABT */
    ldr     r0, =0x2000FF00
    sub     r0, r0, r4, lsl #9
    mov     sp, r0

    cps     #0x12               /* MODE_IRQ */
    ldr     r0, =0x2000F700
    sub     r0, r0, r4, lsl #9
    mov     sp, r0

    cps     #0x13               /* MODE_SVC */
    ldr     r0, =0x2000EF00
    sub     r0, r0, r4, lsl #10
    mov     sp, r0

    /* Enable VFPv3-D16 (CPACR CP10/CP11 + FPEXC.EN) on ALL 4 cores! */
    mrc     p15, 0, r0, c1, c0, 2
    orr     r0, r0, #(0xF << 20)
    mcr     p15, 0, r0, c1, c0, 2
    isb
    mov     r0, #0x40000000
    vmsr    fpexc, r0

    cmp     r4, #0
    bne     secondary_entry

    ldr     r0, =_sbss
    ldr     r1, =_ebss
    mov     r2, #0
1:  cmp     r0, r1
    bhs     2f
    str     r2, [r0], #4
    b       1b
2:  bl      big0_full_main
3:  wfi
    b       3b

secondary_entry:
    mov     r0, r4
    bl      worker_core_main
4:  wfi
    b       4b

SVC_Handler:
    movs    pc, lr

Data_Abort_Entry:
    sub     lr, lr, #8          /* Exact faulting STR PC for COW re-execution! */
    stmfd   sp!, {r0-r3, r12, lr}
    bl      cow_data_abort_handler
    ldmfd   sp!, {r0-r3, r12, pc}^

IRQ_Entry:
    sub     lr, lr, #4
    stmfd   sp!, {r0-r3, r12, lr}
    bl      het4_irq_handler
    ldmfd   sp!, {r0-r3, r12, pc}^

Fault_Handler:
    ldr     r0, =0x40000000
    str     lr, [r0, #40]
    mrs     r2, cpsr
    str     r2, [r0, #44]
    ldr     r1, =0xFA11DEAD
    str     r1, [r0]
5:  b       5b
