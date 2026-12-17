    .syntax unified
    .cpu cortex-m0
    .thumb

    .section .isr_vector, "a", %progbits
    .global g_pfnVectors
g_pfnVectors:
    .word   0x20000800
    .word   Reset_Handler
    .word   Fault_Handler
    .word   Fault_Handler
    .word   0, 0, 0, 0, 0, 0, 0
    .word   SVC_Handler         /* #11 SVCall */
    .word   0, 0
    .word   PendSV_Handler      /* #14 PendSV */
    .word   SysTick_Handler     /* #15 SysTick */
    .word   TMR0_IRQHandler     /* #16 External IRQ0 */

    .section .text.Reset_Handler
    .global Reset_Handler
    .type   Reset_Handler, %function
Reset_Handler:
    ldr     r0, =_sbss
    ldr     r1, =_ebss
    movs    r2, #0
1:  cmp     r0, r1
    bhs     2f
    stmia   r0!, {r2}
    b       1b
2:  bl      main
3:  wfi
    b       3b

    .global Fault_Handler
    .type   Fault_Handler, %function
Fault_Handler:
    ldr     r0, =0x40000000
    ldr     r1, =0xFA11DEAD
    str     r1, [r0]
4:  b       4b
