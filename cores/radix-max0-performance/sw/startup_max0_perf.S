    .syntax unified
    .cpu cortex-a7
    .fpu vfpv3-d16
    .arm

    .section .vectors, "ax", %progbits
    .global _Reset_Vectors
_Reset_Vectors:
    b       Reset_Handler       /* 0x00 Reset */
    b       Fault_Handler       /* 0x04 Undefined */
    b       SVC_Entry           /* 0x08 SVC */
    b       Fault_Handler       /* 0x0C Prefetch Abort */
    b       DABT_Entry          /* 0x10 Data Abort (4KB COW recovery!) */
    nop                         /* 0x14 Reserved */
    b       IRQ_Entry           /* 0x18 IRQ (LegDIC SGI & Private Timer PPI #29) */
    b       Fault_Handler       /* 0x1C FIQ */

    .section .text.boot, "ax", %progbits
    .global Reset_Handler
Reset_Handler:
    /* Enable VFPv3-D16 in CPACR & FPEXC */
    mov     r0, #0x00F00000
    mcr     p15, 0, r0, c1, c0, 2
    isb
    mov     r0, #0x40000000
    vmsr    fpexc, r0

    /* Read CPU ID [1:0] from MPIDR */
    mrc     p15, 0, r4, c0, c0, 5
    and     r4, r4, #3

    /* Per-CPU IRQ stack (2 KB/CPU at 0x20010000..0x2000E000) */
    cps     #0x12
    ldr     r0, =0x20010000
    sub     r0, r0, r4, lsl #11
    mov     sp, r0

    /* Per-CPU ABT stack (1 KB/CPU at 0x2000E000..0x2000D000) */
    cps     #0x17
    ldr     r0, =0x2000E000
    sub     r0, r0, r4, lsl #10
    mov     sp, r0

    /* Per-CPU SVC stack (2 KB/CPU at 0x2000D000..0x2000B000) */
    cps     #0x13
    ldr     r0, =0x2000D000
    sub     r0, r0, r4, lsl #11
    mov     sp, r0

    cmp     r4, #0
    bne     secondary_boot

    ldr     r0, =_sbss
    ldr     r1, =_ebss
    mov     r2, #0
1:  cmp     r0, r1
    bhs     2f
    str     r2, [r0], #4
    b       1b
2:  bl      cpu0_dual_main
3:  wfi
    b       3b

secondary_boot:
    mov     r0, r4
    bl      cpu1_dual_main
4:  wfi
    b       4b

SVC_Entry:
    stmfd   sp!, {r1-r3, r12, lr}
    bl      max0_perf_svc_handler
    ldmfd   sp!, {r1-r3, r12, pc}^

DABT_Entry:
    sub     lr, lr, #8
    stmfd   sp!, {r0-r3, r12, lr}
    bl      max0_perf_dabt_cow_handler
    ldmfd   sp!, {r0-r3, r12, pc}^

IRQ_Entry:
    sub     lr, lr, #4
    stmfd   sp!, {r0-r3, r12, lr}
    bl      max0_perf_irq_dispatch
    ldmfd   sp!, {r0-r3, r12, pc}^

Fault_Handler:
    ldr     r0, =0x40000000
    ldr     r1, =0xFA11DEAD
    str     r1, [r0]
5:  b       5b

/* High-ILP A32 Partial Dual-Issue Hot Kernel (ALU+ALU, MOVW+MOVT, ALU+Branch!) */
    .global a7_dual_issue_kernel
    .type   a7_dual_issue_kernel, %function
a7_dual_issue_kernel:
    /* r0 = iterations (e.g. 64), returns checksum in r0 */
    stmfd   sp!, {r4-r9, lr}
    movw    r1, #0x1234
    movt    r1, #0x5678
    movw    r2, #0x9ABC
    movt    r2, #0xDEF0
    mov     r3, #0x11
    mov     r4, #0x22
    mov     r5, #0x33
    mov     r6, #0x44
    mov     r7, #0x55
    mov     r8, #0x66
1:  add     r1, r1, r3
    eor     r2, r2, r4
    add     r5, r5, #7
    sub     r6, r6, #3
    orr     r7, r7, #5
    bic     r8, r8, #1
    add     r3, r3, #1
    add     r4, r4, #2
    add     r1, r1, r5
    eor     r2, r2, r6
    add     r7, r7, r8
    subs    r0, r0, #1
    bne     1b
    eor     r0, r1, r2
    add     r0, r0, r7
    ldmfd   sp!, {r4-r9, pc}

/* Thumb-2 Interworking Kernel (compiled in .thumb to test BX/BLX + T32 SDIV/UDIV + Dual-Issue!) */
    .thumb
    .thumb_func
    .global thumb2_interwork_div_kernel
    .type   thumb2_interwork_div_kernel, %function
thumb2_interwork_div_kernel:
    /* r0 = dividend, r1 = divisor -> returns (sdiv(r0,r1) ^ udiv(r0,r1)) + r2 */
    sdiv    r2, r0, r1
    udiv    r3, r0, r1
    add     r0, r2, r3
    bx      lr
