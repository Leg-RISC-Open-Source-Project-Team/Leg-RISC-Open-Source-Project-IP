        .syntax unified
        .arch armv7-r

        .equ MMIO,     0x40000000
        .equ MODE_USR, 0x10
        .equ MODE_SVC, 0x13
        .equ MODE_ABT, 0x17
        .equ MODE_UND, 0x1B
        .equ MODE_SYS, 0x1F

        .section .vectors, "ax"
        .arm
        .global _start
_start:
        b       _reset
        b       _und_handler
        b       _svc_handler
        b       _pabt_handler
        b       _dabt_handler
        b       .
        b       _bad_irq
        b       _bad_irq

        .text
        .arm
_reset:
        cpsid   if, #MODE_ABT
        ldr     sp, =0x0007E000
        cpsid   if, #MODE_UND
        ldr     sp, =0x0007C000
        cpsid   if, #MODE_SVC
        ldr     sp, =0x0007A000
        cpsid   if, #MODE_SYS
        ldr     sp, =0x00078000

        ldr     r0, =__bss_start
        ldr     r1, =__bss_end
        mov     r2, #0
1:      cmp     r0, r1
        strlo   r2, [r0], #4
        blo     1b

        bl      gate2_main
        b       .

_bad_irq:
        ldr     r0, =MMIO
        ldr     r1, =0xDEAD0002
        str     r1, [r0, #4]
        b       .

@ SVC #0 elevates USR caller back to privileged MODE_SYS (sharing SP & LR with USR!)
_svc_handler:
        push    {r12}
        mrs     r12, spsr
        bic     r12, r12, #0x1F
        orr     r12, r12, #MODE_SYS
        msr     spsr_cxsf, r12
        pop     {r12}
        movs    pc, lr

@ Undefined Instruction Handler (6 regs = 24B, 8-byte aligned AAPCS stack)
_und_handler:
        push    {r0-r3, r12, lr}
        mrs     r3, spsr
        mov     r0, #1                  @ kind = UND
        mov     r1, #0
        sub     r2, lr, #4
        tst     r3, #0x20
        addne   r2, lr, #-2
        bl      gate2_on_trap
        pop     {r0-r3, r12, lr}
        movs    pc, lr

@ Prefetch Abort Handler
_pabt_handler:
        push    {r0-r3, r12, lr}
        ldr     r0, =g_trap
        str     lr, [r0, #48]           @ save last_lr
        mrc     p15, 0, r1, c5, c0, 1   @ IFSR
        mrc     p15, 0, r2, c6, c0, 2   @ IFAR
        mrs     r3, spsr
        mov     r0, #2                  @ kind = PABT
        bl      gate2_on_trap_ext
        pop     {r0-r3, r12, lr}
        subs    pc, lr, #4              @ re-execute exact faulting instruction at fault_PC!

@ Data Abort Handler
_dabt_handler:
        push    {r0-r3, r12, lr}
        ldr     r0, =g_trap
        str     lr, [r0, #48]           @ save last_lr
        mrc     p15, 0, r1, c5, c0, 0   @ DFSR
        mrc     p15, 0, r2, c6, c0, 0   @ DFAR
        mrs     r3, spsr
        mov     r0, #3                  @ kind = DABT
        bl      gate2_on_trap_ext
        pop     {r0-r3, r12, lr}
        subs    pc, lr, #8              @ re-execute exact faulting load/store at fault_PC!

        .global mpu_set_region
mpu_set_region:
        mcr     p15, 0, r0, c6, c2, 0
        mcr     p15, 0, r1, c6, c1, 0
        mcr     p15, 0, r2, c6, c1, 2
        mcr     p15, 0, r3, c6, c1, 4
        dsb
        isb
        bx      lr

        .global mpu_get_region
mpu_get_region:
        push    {r4}
        mcr     p15, 0, r0, c6, c2, 0
        mrc     p15, 0, r4, c6, c1, 0
        str     r4, [r1]
        mrc     p15, 0, r4, c6, c1, 2
        str     r4, [r2]
        mrc     p15, 0, r4, c6, c1, 4
        str     r4, [r3]
        pop     {r4}
        bx      lr

        .global cp15_read_mpuir
cp15_read_mpuir:
        mrc     p15, 0, r0, c0, c0, 4
        bx      lr

        .global cp15_read_sctlr
cp15_read_sctlr:
        mrc     p15, 0, r0, c1, c0, 0
        bx      lr

        .global cp15_write_sctlr
cp15_write_sctlr:
        mcr     p15, 0, r0, c1, c0, 0
        dsb
        isb
        bx      lr

        .global usr_try_mrc_sctlr
usr_try_mrc_sctlr:
        mov     r0, #0x77
        mrc     p15, 0, r0, c1, c0, 0
        bx      lr

        .global call_addr_r0
call_addr_r0:
        push    {r4, lr}
        mov     r4, r0
        mov     r0, r1
        blx     r4
        pop     {r4, pc}

        .global payload_a32_start
payload_a32_start:
        add     r0, r0, #0x77
        bx      lr

        .thumb
        .align 2
        .global thumb_write32
        .thumb_func
thumb_write32:
        str     r1, [r0, #0]
        bx      lr

        .align 2
        .global payload_t32_start
payload_t32_start:
        adds    r0, r0, #0x33
        eors    r0, r0
        movw    r0, #0x5432
        bx      lr
