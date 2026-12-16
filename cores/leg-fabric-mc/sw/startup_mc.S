    .syntax unified
    .cpu cortex-m3
    .thumb

    .section .isr_vector, "a", %progbits
    .global g_pfnVectors
g_pfnVectors:
    .word   0x20000800          /* #0  Initial MSP for Core 0 (works in 2 KB .. 32 KB Shared SRAM) */
    .word   Reset_Handler       /* #1  Reset */
    .word   Fault_Handler       /* #2  NMI */
    .word   Fault_Handler       /* #3  HardFault */
    .rept   12
    .word   Fault_Handler
    .endr
    .word   IPI_IRQHandler      /* #16 External IRQ0: LegFabric-MC Inter-Processor Interrupt */

    .section .text.Reset_Handler
    .global Reset_Handler
    .type   Reset_Handler, %function
Reset_Handler:
    ldr     r0, =0x50000000
    ldr     r4, [r0]            /* r4 = core_id (0..3) */

    /* Assign dedicated 384-byte stack per core inside low 2 KB: MSP = 0x20000800 - core_id * 0x0180 */
    ldr     r1, =0x20000800
    movw    r2, #0x0180
    muls    r2, r4, r2
    subs    r1, r1, r2
    msr     msp, r1
    isb

    cmp     r4, #0
    bne     .Lsecondary_entry

    ldr     r0, =_sbss
    ldr     r1, =_ebss
    movs    r2, #0
.Lbss_loop:
    cmp     r0, r1
    bhs     .Lbss_done
    str     r2, [r0], #4
    b       .Lbss_loop
.Lbss_done:

    ldr     r0, =_sdata
    ldr     r1, =_edata
    ldr     r2, =_sidata
.Ldata_loop:
    cmp     r0, r1
    bhs     .Ldata_done
    ldr     r3, [r2], #4
    str     r3, [r0], #4
    b       .Ldata_loop
.Ldata_done:
    dsb
    bl      bsp_core0_main
1:  wfi
    b       1b

.Lsecondary_entry:
    mov     r0, r4
    bl      secondary_core_main
2:  wfi
    b       2b

    .section .text.Fault_Handler
    .type   Fault_Handler, %function
Fault_Handler:
    ldr     r0, =0x40000000
    ldr     r1, =0xFA11DEAD
    str     r1, [r0]
3:  b       3b
