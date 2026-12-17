    .syntax unified
    .cpu cortex-m0plus
    .thumb

    .section .isr_vector, "a", %progbits
    .global g_pfnVectors
g_pfnVectors:
    .word   0x20000800
    .word   Reset_Handler
    .word   Fault_Handler
    .word   HardFault_ROM_Handler
    .rept   7
    .word   Fault_Handler
    .endr
    .word   SVC_ROM_Handler
    .word   0, 0, Fault_Handler, Fault_Handler
    .word   IPI_IRQHandler

    .section .text.Reset_Handler
    .global Reset_Handler
    .type   Reset_Handler, %function
Reset_Handler:
    /* Read single-cycle fast IOPORT CPUID_FAST at 0xD0000000! */
    ldr     r0, =0xD0000000
    ldr     r4, [r0]
    ldr     r1, =0x20000800
    lsls    r2, r4, #11         /* 2 KB stack per core */
    subs    r1, r1, r2
    msr     msp, r1
    isb

    cmp     r4, #0
    bne     1f

    ldr     r0, =_sbss
    ldr     r1, =_ebss
    movs    r2, #0
2:  cmp     r0, r1
    bhs     3f
    stmia   r0!, {r2}
    b       2b
3:  bl      core0_main
4:  wfi
    b       4b

1:  mov     r0, r4
    bl      core1_main
5:  wfi
    b       5b

    /* Precise MPU Unprivileged Fault Handler (relocated into SRAM VTOR!) */
    .global HardFault_SRAM_Handler
    .type   HardFault_SRAM_Handler, %function
HardFault_SRAM_Handler:
    /* Read stacked PC at [MSP + 24], advance past faulting 16-bit STR (+2),
       and restore privileged Thread mode (CONTROL = 0) before returning! */
    mrs     r0, msp
    ldr     r1, [r0, #24]
    adds    r1, r1, #2
    str     r1, [r0, #24]
    movs    r2, #0
    msr     control, r2
    isb
    ldr     r0, =g_mpu_faults_caught
    ldr     r1, [r0]
    adds    r1, r1, #1
    str     r1, [r0]
    bx      lr

    .global Fault_Handler
    .global HardFault_ROM_Handler
    .type   Fault_Handler, %function
    .type   HardFault_ROM_Handler, %function
HardFault_ROM_Handler:
Fault_Handler:
    ldr     r0, =0x40000000
    ldr     r1, =0xFA11DEAD
    str     r1, [r0]
6:  b       6b
