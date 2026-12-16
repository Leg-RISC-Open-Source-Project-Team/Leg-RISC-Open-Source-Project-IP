        .syntax unified
        .arch armv7-r

        .equ MMIO,     0x40000000
        .equ MODE_USR, 0x10
        .equ MODE_FIQ, 0x11
        .equ MODE_IRQ, 0x12
        .equ MODE_SVC, 0x13
        .equ MODE_ABT, 0x17
        .equ MODE_UND, 0x1B
        .equ MODE_SYS, 0x1F

        .equ STACK_FIQ, 0x000EC000
        .equ STACK_IRQ, 0x000E8000
        .equ STACK_SVC, 0x000E4000
        .equ STACK_ABT, 0x000E0000
        .equ STACK_UND, 0x000DC000
        .equ STACK_USR, 0x000D8000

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
        b       _irq_handler
        b       _fiq_handler

        .text
        .arm
_reset:
        cpsid   if, #MODE_FIQ
        ldr     sp, =STACK_FIQ
        cpsid   if, #MODE_IRQ
        ldr     sp, =STACK_IRQ
        cpsid   if, #MODE_ABT
        ldr     sp, =STACK_ABT
        cpsid   if, #MODE_UND
        ldr     sp, =STACK_UND
        cpsid   if, #MODE_SYS
        ldr     sp, =STACK_USR
        cpsid   if, #MODE_SVC
        ldr     sp, =STACK_SVC

        @ Zero .bss
        ldr     r0, =__bss_start
        ldr     r1, =__bss_end
        mov     r2, #0
1:      cmp     r0, r1
        strlo   r2, [r0], #4
        blo     1b

        bl      gate1_main
        b       .

_und_handler:
_pabt_handler:
_dabt_handler:
        ldr     r0, =MMIO
        ldr     r1, =0xBAD00BAD
        str     r1, [r0, #4]
        b       .

@ ============================================================================
@ Phase 1: Deterministic 7-Mode Banked Register & SPSR Isolation Matrix
@ uint32_t gate1_test_7mode_isolation(uint32_t *out_dump)
@ ============================================================================
        .global gate1_test_7mode_isolation
        .type gate1_test_7mode_isolation, %function
gate1_test_7mode_isolation:
        push    {r4-r11, lr}
        mov     r4, r0                  @ out_dump pointer
        mov     r5, sp                  @ save C SVC stack pointer

        @ 1. Write SYS (shared with USR) R8..R12, SP_sys, LR_sys
        cpsid   if, #MODE_SYS
        ldr     r8,  =0x1F085508
        ldr     r9,  =0x1F095509
        ldr     r10, =0x1F0A550A
        ldr     r11, =0x1F0B550B
        ldr     r12, =0x1F0C550C
        ldr     sp,  =0x000B0000
        ldr     lr,  =0x1F0E550E

        @ 2. Write FIQ private R8_fiq..R14_fiq + SPSR_fiq
        cpsid   if, #MODE_FIQ
        ldr     r8,  =0x1108AA08
        ldr     r9,  =0x1109AA09
        ldr     r10, =0x110AAA0A
        ldr     r11, =0x110BAA0B
        ldr     r12, =0x110CAA0C
        ldr     sp,  =0x000B4000
        ldr     lr,  =0x110EAA0E
        ldr     r0,  =0xA00001D0
        msr     spsr_cxsf, r0

        @ 3. Write IRQ SP_irq, LR_irq, SPSR_irq
        cpsid   if, #MODE_IRQ
        ldr     sp,  =0x000B8000
        ldr     lr,  =0x120EBB0E
        ldr     r0,  =0x600001D3
        msr     spsr_cxsf, r0

        @ 4. Write ABT SP_abt, LR_abt, SPSR_abt
        cpsid   if, #MODE_ABT
        ldr     sp,  =0x000BC000
        ldr     lr,  =0x170EDD0E
        ldr     r0,  =0x900001D2
        msr     spsr_cxsf, r0

        @ 5. Write UND SP_und, LR_und, SPSR_und
        cpsid   if, #MODE_UND
        ldr     sp,  =0x000C0000
        ldr     lr,  =0x1B0EEE0E
        ldr     r0,  =0x500001D7
        msr     spsr_cxsf, r0

        @ 6. Drop to USR mode (0x10), verify shared SYS SP/LR, update them, test ignored CPS, return via SVC #0x7F
        cpsid   if, #MODE_SVC
        mov     r6, #0                  @ error bitmap
        cps     #MODE_USR
        ldr     r0, =0x000B0000
        cmp     sp, r0
        orrne   r6, r6, #1
        ldr     r0, =0x1F0E550E
        cmp     lr, r0
        orrne   r6, r6, #2
        @ Attempt privileged CPS #MODE_SVC while in USR (must be ignored!)
        cps     #MODE_SVC
        mrs     r0, cpsr
        and     r0, r0, #0x1F
        cmp     r0, #MODE_USR
        orrne   r6, r6, #4
        @ Update SP_usr / LR_usr from USR mode
        ldr     sp, =0x000B0100
        ldr     lr, =0x100E770E
        svc     #0x7F                   @ elevates back to MODE_SVC!

        @ 7. Back in SVC: set distinct SVC LR and SPSR_svc, test STM ^ user-bank dump!
        cpsid   if, #MODE_SVC
        ldr     lr, =0x130ECC0E
        ldr     r0, =0x300001DF
        msr     spsr_cxsf, r0

        @ out_dump[0..6] = STMIA user-bank {r8-r14}^ while in SVC!
        stmia   r4, {r8-r14}^
        add     r7, r4, #28

        @ out_dump[7..9] = SVC sp_saved, lr_svc, spsr_svc
        mrs     r0, spsr
        str     r5, [r7], #4
        str     lr, [r7], #4
        str     r0, [r7], #4

        @ out_dump[10..17] = FIQ r8..r14 + spsr_fiq
        cpsid   if, #MODE_FIQ
        mrs     r0, spsr
        stmia   r7!, {r8-r14}
        str     r0, [r7], #4

        @ out_dump[18..20] = IRQ sp, lr, spsr
        cpsid   if, #MODE_IRQ
        mrs     r0, spsr
        str     sp, [r7], #4
        str     lr, [r7], #4
        str     r0, [r7], #4

        @ out_dump[21..23] = ABT sp, lr, spsr
        cpsid   if, #MODE_ABT
        mrs     r0, spsr
        str     sp, [r7], #4
        str     lr, [r7], #4
        str     r0, [r7], #4

        @ out_dump[24..26] = UND sp, lr, spsr
        cpsid   if, #MODE_UND
        mrs     r0, spsr
        str     sp, [r7], #4
        str     lr, [r7], #4
        str     r0, [r7], #4

        @ out_dump[27..28] = SYS sp, lr (must match USR updates 0x000B0100, 0x100E770E!)
        cpsid   if, #MODE_SYS
        str     sp, [r7], #4
        str     lr, [r7], #4

        @ Restore working runtime stacks
        ldr     sp, =STACK_USR
        cpsid   if, #MODE_FIQ
        ldr     sp, =STACK_FIQ
        cpsid   if, #MODE_IRQ
        ldr     sp, =STACK_IRQ
        cpsid   if, #MODE_ABT
        ldr     sp, =STACK_ABT
        cpsid   if, #MODE_UND
        ldr     sp, =STACK_UND
        cpsid   if, #MODE_SVC
        mov     sp, r5

        mov     r0, r6
        pop     {r4-r11, pc}

@ ============================================================================
@ Phase 2: High-Frequency Asynchronous Nested Preemption Torture
@ FIQ > IRQ > SVC > USR (A32 + T32)
@ ============================================================================
        .global gate1_run_nested_torture
        .type gate1_run_nested_torture, %function
gate1_run_nested_torture:
        push    {r4-r11, lr}
        ldr     r1, =g_svc_saved_sp
        str     sp, [r1]

        mov     r4, r0                  @ total USR rounds

        @ Seed FIQ private banked R8_fiq..R13_fiq (zero stack used during FIQ!)
        cpsid   if, #MODE_FIQ
        ldr     r8,  =0xF1080000
        ldr     r9,  =0xF1091357
        ldr     r10, =MMIO
        ldr     r11, =g_gate1_stats
        eor     r12, r8, #0x5A
        ldr     sp,  =STACK_FIQ

        @ Reset IRQ / USR / SVC torture stacks
        cpsid   if, #MODE_IRQ
        ldr     sp,  =STACK_IRQ
        cpsid   if, #MODE_SYS
        ldr     sp,  =STACK_USR
        cpsid   if, #MODE_SVC
        ldr     sp,  =STACK_SVC

        @ Configure high-frequency random FIQ & IRQ intervals and enable both!
        ldr     r0, =MMIO
        ldr     r1, =0x007F0040         @ FIQ every 24..87 cycles
        str     r1, [r0, #0x18]
        ldr     r1, =0x00FF00C0         @ IRQ every 128..383 cycles
        str     r1, [r0, #0x1C]
        mov     r1, #3                  @ enable FIQ (b0) + IRQ (b1)
        str     r1, [r0, #0x14]

        @ Drop to MODE_USR with BOTH IRQ and FIQ unmasked (CPSR = 0x10)!
        mov     r0, #MODE_USR
        msr     cpsr_c, r0

        @ ---- USR Mode Dense Arithmetic + Interworking Loop ----
        mov     r5, #0                  @ round = 0
        ldr     r6, =0x12345678         @ rolling USR accumulator
usr_loop:
        cmp     r5, r4
        bhs     usr_done

        @ Stamp USR mode-tagged fingerprints into R8..R11 & R12
        ldr     r0, =0x10080000
        eor     r8, r0, r5
        ldr     r0, =0x10090000
        eor     r9, r0, r5
        ldr     r0, =0x100A0000
        eor     r10, r0, r5
        ldr     r0, =0x100B0000
        eor     r11, r0, r5
        ldr     r0, =0x100C0000
        eor     r12, r0, r5

        @ A32 dense integer/DSP arithmetic step
        clz     r1, r6
        uxtab   r1, r1, r6, ror #8
        movw    r2, #0x45D9
        mla     r6, r1, r2, r6
        eor     r6, r6, r5, lsl #7
        ror     r6, r6, #13

        @ Verify R12 before SVC #1, invoke SVC #1 (preemptible by IRQ & FIQ!), re-verify R12!
        ldr     r0, =0x100C0000
        eor     r0, r0, r5
        cmp     r12, r0
        bne     usr_bad
        svc     #1
        ldr     r0, =0x100C0000
        eor     r0, r0, r5
        cmp     r12, r0
        bne     usr_bad

        @ Interwork A32 -> T32 Thumb worker (which itself invokes T16 SVC #2!)
        mov     r0, r6
        mov     r1, r5
        blx     gate1_thumb_step
        mov     r6, r0

        @ Verify callee-saved USR R8..R11 & SP_usr experienced ZERO crosstalk!
        ldr     r0, =0x10080000
        eor     r0, r0, r5
        cmp     r8, r0
        bne     usr_bad
        ldr     r0, =0x10090000
        eor     r0, r0, r5
        cmp     r9, r0
        bne     usr_bad
        ldr     r0, =0x100A0000
        eor     r0, r0, r5
        cmp     r10, r0
        bne     usr_bad
        ldr     r0, =0x100B0000
        eor     r0, r0, r5
        cmp     r11, r0
        bne     usr_bad
        ldr     r0, =STACK_USR
        cmp     sp, r0
        bne     usr_bad

        add     r5, r5, #1
        b       usr_loop

usr_bad:
        ldr     r1, =g_gate1_stats
        ldr     r2, [r1, #68]
        add     r2, r2, #1
        str     r2, [r1, #68]

usr_done:
        ldr     r1, =g_gate1_stats
        str     r6, [r1, #72]           @ usr_final_acc
        svc     #0xFE                   @ finish torture & return to gate1_main!

torture_exit_in_svc:
        cpsid   if, #MODE_SVC
        ldr     r0, =MMIO
        mov     r1, #0
        str     r1, [r0, #0x14]         @ stop IRQ/FIQ generator
        str     r1, [r0, #0x08]
        str     r1, [r0, #0x0C]

        @ Snapshot final FIQ private banked registers
        cpsid   if, #MODE_FIQ
        ldr     r0, =g_gate1_stats
        str     r8,  [r0, #20]
        str     r9,  [r0, #24]
        str     r12, [r0, #28]
        str     sp,  [r0, #32]

        cpsid   if, #MODE_SVC
        ldr     r1, =g_svc_saved_sp
        ldr     sp, [r1]
        pop     {r4-r11, pc}

@ ============================================================================
@ SVC Handler: supports #0x7F (7-mode test), #0xFE (torture exit), #1 (A32), #2 (T32)
@ Re-enables IRQ & FIQ inside #1/#2 so FIQ > IRQ > SVC > USR 4-deep nesting occurs!
@ ============================================================================
_svc_handler:
        push    {r0-r3}
        mrs     r0, spsr
        tst     r0, #0x20               @ Thumb caller?
        ldreq   r1, [lr, #-4]
        ldrhne  r1, [lr, #-2]
        and     r1, r1, #0xFF
        cmp     r1, #0x7F
        beq     svc_ret_priv
        cmp     r1, #0xFE
        beq     svc_torture_done

        @ Normal torture SVC (#1 from A32 USR or #2 from T32 USR)
        push    {r4-r12, lr}
        push    {r0}                    @ save SPSR_svc on SVC stack

        ldr     r4, =g_gate1_stats
        @ Verify caller was MODE_USR (0x10)
        and     r2, r0, #0x1F
        cmp     r2, #MODE_USR
        bne     svc_bad

        ldr     r2, [r4, #52]
        add     r5, r2, #1
        str     r5, [r4, #52]           @ svc_total++
        tst     r0, #0x20
        ldreq   r2, [r4, #56]
        addeq   r2, r2, #1
        streq   r2, [r4, #56]           @ svc_from_a32++
        ldrne   r2, [r4, #60]
        addne   r2, r2, #1
        strne   r2, [r4, #60]           @ svc_from_t32++

        @ Unmask BOTH IRQ and FIQ inside SVC handler -> enables IRQ > SVC and FIQ > IRQ > SVC!
        cpsie   if

        @ Stamp SVC mode-tagged fingerprints into R8..R12 and compute verified sum
        ldr     r0, =0x13080000
        eor     r8, r0, r5
        ldr     r0, =0x13090000
        eor     r9, r0, r5
        ldr     r0, =0x130A0000
        eor     r10, r0, r5
        ldr     r0, =0x130B0000
        eor     r11, r0, r5
        ldr     r0, =0x130C0000
        eor     r12, r0, r5

        mov     r2, #12
        mov     r3, #0
1:      add     r3, r3, r8
        eor     r3, r3, r9, ror #5
        add     r3, r3, r10
        eor     r3, r3, r11, ror #11
        add     r3, r3, r12
        subs    r2, r2, #1
        bne     1b

        @ Re-check R8 & R12 still hold exact SVC fingerprint after any IRQ/FIQ preemption!
        ldr     r0, =0x13080000
        eor     r0, r0, r5
        cmp     r8, r0
        bne     svc_bad
        ldr     r0, =0x130C0000
        eor     r0, r0, r5
        cmp     r12, r0
        bne     svc_bad
        b       svc_exit

svc_bad:
        cpsid   i
        ldr     r4, =g_gate1_stats
        ldr     r2, [r4, #64]
        add     r2, r2, #1
        str     r2, [r4, #64]

svc_exit:
        cpsid   i
        pop     {r0}
        msr     spsr_cxsf, r0
        pop     {r4-r12, lr}
        pop     {r0-r3}
        @ Verify SVC stack pointer balanced at STACK_SVC
        cmp     sp, #STACK_SVC
        bne     _und_handler
        movs    pc, lr

svc_ret_priv:
        pop     {r0-r3}
        @ Elevate saved SPSR mode from USR (0x10) to SVC (0x13) and mask I/F
        mrs     r0, spsr
        bic     r0, r0, #0x1F
        orr     r0, r0, #(0xC0 | MODE_SVC)
        msr     spsr_cxsf, r0
        movs    pc, lr

svc_torture_done:
        pop     {r0-r3}
        b       torture_exit_in_svc

@ ============================================================================
@ IRQ Handler: CPSR.I=1, CPSR.F=0 (FIQ remains LIVE and preempts IRQ asynchronously!)
@ ============================================================================
_irq_handler:
        push    {r0-r5, r8-r12, lr}
        mrs     r0, spsr
        push    {r0}

        @ Ack IRQ line at exit so USR/SVC get guaranteed forward progress

        ldr     r4, =g_gate1_stats
        ldr     r5, [r4, #36]
        add     r5, r5, #1
        str     r5, [r4, #36]           @ irq_total++

        and     r2, r0, #0x1F
        cmp     r2, #MODE_SVC
        beq     irq_was_svc
        cmp     r2, #MODE_USR
        beq     irq_was_usr
        b       irq_bad

irq_was_svc:
        ldr     r2, [r4, #40]
        add     r2, r2, #1
        str     r2, [r4, #40]
        b       irq_work
irq_was_usr:
        ldr     r2, [r4, #44]
        add     r2, r2, #1
        str     r2, [r4, #44]

irq_work:
        @ Mutate shared R8..R12 with IRQ-tagged fingerprints while FIQ is unmasked!
        @ If FIQ preempts right here, FIQ's banked R8_fiq..R12_fiq MUST have zero crosstalk!
        ldr     r0, =0x12080000
        eor     r8, r0, r5
        ldr     r0, =0x12090000
        eor     r9, r0, r5
        ldr     r0, =0x120A0000
        eor     r10, r0, r5
        ldr     r0, =0x120B0000
        eor     r11, r0, r5
        ldr     r0, =0x120C0000
        eor     r12, r0, r5

        mov     r2, #4
        mov     r3, #0
1:      add     r3, r3, r8
        eor     r3, r3, r9
        add     r3, r3, r10
        eor     r3, r3, r11
        add     r3, r3, r12
        subs    r2, r2, #1
        bne     1b

        @ Verify IRQ's R8..R12 were NOT touched by any nested FIQ preemption!
        ldr     r0, =0x12080000
        eor     r0, r0, r5
        cmp     r8, r0
        bne     irq_bad
        ldr     r0, =0x120B0000
        eor     r0, r0, r5
        cmp     r11, r0
        bne     irq_bad
        ldr     r0, =0x120C0000
        eor     r0, r0, r5
        cmp     r12, r0
        bne     irq_bad
        b       irq_exit

irq_bad:
        ldr     r4, =g_gate1_stats
        ldr     r2, [r4, #48]
        add     r2, r2, #1
        str     r2, [r4, #48]

irq_exit:
        ldr     r1, =MMIO
        mov     r2, #0
        str     r2, [r1, #0x0C]
        pop     {r0}
        msr     spsr_cxsf, r0
        pop     {r0-r5, r8-r12, lr}
        cmp     sp, #STACK_IRQ
        bne     _und_handler
        subs    pc, lr, #4

@ ============================================================================
@ FIQ Handler: ZERO stack pushes, ZERO R0..R7 usage!
@ Exclusively uses private banked R8_fiq..R14_fiq across thousands of preemptions!
@ ============================================================================
_fiq_handler:
        @ Verify R12_fiq canary == R8_fiq ^ 0x5A, SP_fiq == STACK_FIQ, R10_fiq == MMIO
        eor     r12, r12, r8
        cmp     r12, #0x5A
        bne     fiq_bad
        cmp     sp, #STACK_FIQ
        bne     fiq_bad
        cmp     r10, #MMIO
        bne     fiq_bad

        @ Ack FIQ via persistent R10_fiq
        mov     r12, #0
        str     r12, [r10, #0x08]

        @ Advance FIQ private R8_fiq counter & R9_fiq rolling hash
        add     r8, r8, #1
        eor     r9, r8, r9, ror #27

        @ Classify preempted mode from SPSR_fiq
        mrs     r12, spsr
        and     r12, r12, #0x1F
        cmp     r12, #MODE_IRQ
        beq     fiq_was_irq
        cmp     r12, #MODE_SVC
        beq     fiq_was_svc
        cmp     r12, #MODE_USR
        beq     fiq_was_usr
        b       fiq_bad

fiq_was_irq:
        ldr     r12, [r11, #4]
        add     r12, r12, #1
        str     r12, [r11, #4]
        b       fiq_cnt_done
fiq_was_svc:
        ldr     r12, [r11, #8]
        add     r12, r12, #1
        str     r12, [r11, #8]
        b       fiq_cnt_done
fiq_was_usr:
        ldr     r12, [r11, #12]
        add     r12, r12, #1
        str     r12, [r11, #12]

fiq_cnt_done:
        ldr     r12, [r11, #0]
        add     r12, r12, #1
        str     r12, [r11, #0]
        eor     r12, r8, #0x5A          @ re-arm R12_fiq canary
        subs    pc, lr, #4

fiq_bad:
        ldr     r11, =g_gate1_stats
        ldr     r12, [r11, #16]
        add     r12, r12, #1
        str     r12, [r11, #16]
        ldr     r10, =MMIO
        mov     r12, #0
        str     r12, [r10, #0x08]
        eor     r12, r8, #0x5A
        subs    pc, lr, #4

        .bss
        .align 3
g_svc_saved_sp:
        .space 4
