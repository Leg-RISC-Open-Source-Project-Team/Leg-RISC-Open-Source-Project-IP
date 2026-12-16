        .syntax unified
        .arch armv7-r

        .equ MMIO,       0x40000000
        .equ MODE_FIQ,   0x11
        .equ MODE_SVC,   0x13
        .equ TARGET_FIQ, 10500

        .section .vectors, "ax"
        .arm
        .global _start
_start:
        b       _reset          @ 0x00
        b       _fault          @ 0x04
        b       _fault          @ 0x08
        b       _fault          @ 0x0C
        b       _fault          @ 0x10
        nop                     @ 0x14
        b       _fault          @ 0x18
        @ 0x0000_001C: Fast FIQ Handler placed directly at architectural FIQ vector 0x1C!
        .global _fiq_first_insn
_fiq_first_insn:
        add     r8, r8, #1              @ 0x1C: First Handler instruction (probe_addr = 0x1C)
        str     r9, [r10, #0x08]        @ 0x20: MMIO_FIQ_ACK (dual-issues with ADD r8!)
        subs    pc, lr, #4              @ 0x24: Fast exception return

        .text
        .arm
_reset:
        cpsid   if, #MODE_FIQ
        ldr     sp,  =0x000EC000
        mov     r8,  #0
        mov     r9,  #0
        ldr     r10, =MMIO

        cpsid   if, #MODE_SVC
        ldr     sp,  =0x000E4000

        ldr     r0, =__bss_start
        ldr     r1, =__bss_end
        mov     r2, #0
1:      cmp     r0, r1
        strlo   r2, [r0], #4
        blo     1b

        bl      gate4_main
        b       .

_fault:
        ldr     r0, =MMIO
        mov     r1, #0xEE
        str     r1, [r0, #4]
        b       .

        .global gate4_read_fiq_r8
gate4_read_fiq_r8:
        mrs     r1, cpsr
        cpsid   if, #MODE_FIQ
        mov     r0, r8
        msr     cpsr_c, r1
        bx      lr

        .global gate4_heavy_mem_alu_workload
gate4_heavy_mem_alu_workload:
        push    {r4-r11, lr}
        mov     r4, r0
        mov     r5, r1
        mov     r6, #0
        ldr     r7, =0x9E3779B9

        ldr     r0, =MMIO
        ldr     r1, =_fiq_first_insn
        str     r1, [r0, #0x34]
        ldr     r1, =0x000F0008         @ Random FIQ interval: 8..23 cycles
        str     r1, [r0, #0x18]
        mov     r1, #1
        str     r1, [r0, #0x14]
        cpsie   f

workload_loop:
        ldr     r0, [r4, #0]
        add     r7, r7, #0x11
        ldr     r1, [r4, #4]
        eor     r2, r0, r7, ror #7
        qadd    r3, r2, r1
        mla     r7, r3, r0, r7
        str     r7, [r4, #8]
        uxtab   r2, r7, r3, ror #8

        mov     r8, r2
        eor     r9, r7, #0x5A00
        strd    r8, r9, [r4, #16]
        ldrd    r10, r11, [r4, #16]
        eor     r7, r7, r10
        add     r7, r7, r11

        mov     r0, r7
        eor     r1, r7, r6
        add     r2, r0, r1
        eor     r3, r2, #0xA5
        stmia   r4, {r0-r3}
        ldmia   r4, {r8-r11}
        add     r7, r7, r8
        eor     r7, r7, r11

        mov     r0, r7
        mov     r1, r4
        blx     gate4_thumb_burst
        mov     r7, r0

        add     r6, r6, #1

        tst     r6, #7
        bne     workload_loop
        ldr     r0, =MMIO
        ldr     r1, [r0, #0x24]
        ldr     r2, =TARGET_FIQ
        cmp     r1, r2
        blo     workload_loop

        cpsid   if
        mov     r1, #0
        str     r1, [r0, #0x14]
        str     r1, [r0, #0x08]

        str     r6, [r5]
        mov     r0, r7
        pop     {r4-r11, pc}
