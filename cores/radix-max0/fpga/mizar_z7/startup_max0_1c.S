    .syntax unified
    .arch armv6k
    .fpu vfp
    .arm

    .section .vectors, "ax", %progbits
    .global _Reset_Vectors
_Reset_Vectors:
    b       Reset_Handler       /* 0x00 Reset */
    b       Fault_Handler       /* 0x04 Undefined */
    b       SVC_Handler         /* 0x08 SVC */
    b       Fault_Handler       /* 0x0C Prefetch Abort */
    b       Fault_Handler       /* 0x10 Data Abort */
    nop                         /* 0x14 Reserved */
    b       IRQ_Entry           /* 0x18 IRQ (LegDIC SGI & Private Timer PPI #29) */
    b       Fault_Handler       /* 0x1C FIQ */

    .section .text.boot, "ax", %progbits
    .global Reset_Handler
Reset_Handler:
    /* Read CPU ID [1:0] from CP15 MPIDR: MRC p15, 0, r4, c0, c0, 5 */
    mrc     p15, 0, r4, c0, c0, 5
    and     r4, r4, #3

    /* Setup per-CPU IRQ mode stack (2 KB per CPU at 0x20008000..0x20007800) */
    cps     #0x12               /* MODE_IRQ */
    ldr     r0, =0x20008000
    sub     r0, r0, r4, lsl #11
    mov     sp, r0

    /* Setup per-CPU SVC mode stack (2 KB per CPU at 0x20007800..0x2000C000) */
    cps     #0x13               /* MODE_SVC */
    ldr     r0, =0x20007800
    sub     r0, r0, r4, lsl #11
    mov     sp, r0

    cmp     r4, #0
    bne     secondary_boot

    /* CPU 0 zeroes .bss before waking secondary CPUs */
    ldr     r0, =_sbss
    ldr     r1, =_ebss
    mov     r2, #0
1:  cmp     r0, r1
    bhs     2f
    str     r2, [r0], #4
    b       1b
2:  bl      cpu0_smp_main
3:  wfi
    b       3b

secondary_boot:
    mov     r0, r4
    bl      secondary_smp_main
4:  wfi
    b       4b

SVC_Handler:
    movs    pc, lr

IRQ_Entry:
    sub     lr, lr, #4
    stmfd   sp!, {r0-r3, r12, lr}
    bl      leg11_irq_dispatch
    ldmfd   sp!, {r0-r3, r12, pc}^

Fault_Handler:
    ldr     r0, =0x40000000
    ldr     r1, =0xFA11DEAD
    str     r1, [r0]
5:  b       5b
