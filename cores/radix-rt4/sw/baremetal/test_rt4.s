// ============================================================================
// Project: Leg RISC ISA Open Source Project — Leg v7
// Release: Leg2026-1
// File:    test_rt4.s
// Legv7Realtime ("RT4") Self-Checking Firmware & Superscalar IPC Benchmark
// Verifies: Dual-Issue Superscalar IPC, Banked FIQ R8_fiq..R14_fiq,
// Saturating DSP QADD, SDIV/UDIV, A32<->T32 Interworking + IT block,
// and 8-Region PMSAv7 Hardware MPU Permission Abort!
// ============================================================================
.arm

// Exception Vector Table at 0x0000_0000
    B    rt4_reset            // 0x00: Reset
    B    rt4_und_handler      // 0x04: Undefined Instruction
    B    rt4_svc_handler      // 0x08: SVC
    B    rt4_fail             // 0x0C: Prefetch Abort
    B    rt4_dabt_handler     // 0x10: Data Abort (PMSAv7 MPU fault!)
    NOP                       // 0x14: Reserved
    B    rt4_fail             // 0x18: IRQ
    B    rt4_fiq_handler      // 0x1C: Fast Interrupt (FIQ)

    .org 0x0040
rt4_reset:
    // 1. Initialize banked FIQ register R8_fiq = 0xF100_0000 vs USR/SVC R8 = 0x1234_0000
    CPS  #0x11                // Switch to MODE_FIQ
    MOVW r8, #0x0000
    MOVT r8, #0xF100
    CPS  #0x13                // Switch back to MODE_SVC
    MOVW r8, #0x0000
    MOVT r8, #0x1234

    // 2. Dual-Issue In-Order Superscalar Compute Burst (hazard-free pairs!)
    MOVW r0, #10
    MOVW r1, #20
    MOVW r2, #30
    MOVW r3, #40
    ADD  r0, r0, #5           // Pair 1 Slot 0 (r0 = 15)
    ADD  r1, r1, #7           // Pair 1 Slot 1 (r1 = 27) -> DUAL ISSUE!
    ADD  r2, r2, #9           // Pair 2 Slot 0 (r2 = 39)
    ADD  r3, r3, #11          // Pair 2 Slot 1 (r3 = 51) -> DUAL ISSUE!
    EOR  r4, r0, r1           // Pair 3 Slot 0 (r4 = 15 ^ 27 = 20)
    ORR  r5, r2, r3           // Pair 3 Slot 1 (r5 = 39 | 51 = 55) -> DUAL ISSUE!
    ADD  r6, r4, r5           // r6 = 75

    // 3. Hardware Integer Divide (UDIV) & Saturating Real-Time DSP (QADD)
    MOVW r7, #5
    UDIV r6, r6, r7           // r6 = 75 / 5 = 15
    MOVW r9, #0xFFFF
    MOVT r9, #0x7FFF          // r9 = 0x7FFF_FFFF (INT32_MAX)
    QADD r10, r9, r6          // Saturates to 0x7FFF_FFFF and sets CPSR.Q!
    CMP  r10, r9
    BNE  rt4_fail

    // 4. A32 -> T32 Interworking Call via BX/BLX to T32 Function
    MOVW r0, #thumb_worker+1
    BLX  r0                   // Returns r0 = 0x7777
    MOVW r1, #0x7777
    CMP  r0, r1
    BNE  rt4_fail

    // 5. Trigger Live Low-Latency FIQ via MMIO Doorbell [0x0000_07F0]
    CPSIE f                   // Unmask FIQ
    MOVW r11, #0x07F0
    MOVW r0, #1
    STR  r0, [r11, #0]        // SoC pulses ext_fiq!
    NOP
    NOP
    // Verify main R8 was untouched (0x1234_0000) while FIQ wrote 0xF100_0001 to [0x07E0]
    MOVW r1, #0x0000
    MOVT r1, #0x1234
    CMP  r8, r1
    BNE  rt4_fail
    MOVW r11, #0x07E0
    LDR  r2, [r11, #0]
    MOVW r1, #0x0001
    MOVT r1, #0xF100
    CMP  r2, r1
    BNE  rt4_fail

    // 6. Configure 8-Region PMSAv7 Hardware MPU:
    // Region 0: Base 0x0000_0000, Size 4KB (size_exp=11 -> (11<<1)|1 = 0x17), AP=011 (Full RW = 0x300)
    MOVW r0, #0
    MCR  p15, #0, r0, c6, c2, #0   // RGNR = 0
    MCR  p15, #0, r0, c6, c1, #0   // DRBAR0 = 0x0000_0000
    MOVW r1, #0x0017
    MCR  p15, #0, r1, c6, c1, #2   // DRSR0 = 4KB, Enable=1
    MOVW r1, #0x0300
    MCR  p15, #0, r1, c6, c1, #4   // DRACR0 = AP 011 (Full RW)

    // Region 1 (Higher Priority!): Base 0x0000_0600, Size 256B (size_exp=7 -> (7<<1)|1 = 0x0F), AP=001 (Priv RW, User No-Access!)
    MOVW r0, #1
    MCR  p15, #0, r0, c6, c2, #0   // RGNR = 1
    MOVW r1, #0x0600
    MCR  p15, #0, r1, c6, c1, #0   // DRBAR1 = 0x0000_0600
    MOVW r1, #0x000F
    MCR  p15, #0, r1, c6, c1, #2   // DRSR1 = 256B, Enable=1
    MOVW r1, #0x0100
    MCR  p15, #0, r1, c6, c1, #4   // DRACR1 = AP 001 (Privileged Only!)

    // Seed protected address [0x0000_0600] = 0x5AFE_1234 while still in SVC
    MOVW r2, #0x0600
    MOVW r3, #0x1234
    MOVT r3, #0x5AFE
    STR  r3, [r2, #0]

    // Enable PMSAv7 Hardware MPU (SCTLR.M = 1)
    MOVW r0, #1
    MCR  p15, #0, r0, c1, c0, #0

    // Drop to Unprivileged MODE_USR (0x10) and attempt forbidden write to [0x0000_0600]!
    MOVW r12, #0
    CPS  #0x10
    MOVW r0, #0xBAD0
    STR  r0, [r2, #0]              // MUST TRAP TO DATA ABORT (0x10)!

after_mpu_trap:
    // Data Abort handler returned us to SVC mode and set r12 = 1!
    CMP  r12, #1
    BNE  rt4_fail
    // Verify protected memory [0x0000_0600] was NOT overwritten by User mode!
    LDR  r1, [r2, #0]
    CMP  r1, r3
    BNE  rt4_fail

    // 7. Hardware-Windowed 32-Iteration Dual-Issue Superscalar IPC Kernel ([0x0708] -> [0x070C])
    MOVW r1, #0x0700
    MOVW r7, #32
    MOVW r4, #0
    MOVW r5, #0
    STR  r7, [r1, #8]              // Start hardware IPC window [0x0708]
rt4_ipc_loop:
    LDR  r6, [r2, #0]              // Pair 1 Slot 0: 0-wait DTCM Load
    ADD  r4, r4, #3                // Pair 1 Slot 1: Dual-issued ALU!
    ADD  r5, r5, #7                // Pair 2 Slot 0: ALU
    EOR  r8, r4, r5                // Pair 2 Slot 1: Dual-issued ALU!
    ADD  r9, r6, r4                // Pair 3 Slot 0: ALU (uses loaded r6!)
    ORR  r10, r5, #1               // Pair 3 Slot 1: Dual-issued ALU!
    SUBS r7, r7, #1                // Pair 4 Slot 0: Loop decrement
    BNE  rt4_ipc_loop              // Loop branch
    STR  r4, [r1, #12]             // Stop hardware IPC window [0x070C]

    // All RT4 checks passed! Write 0xA704_CAFE to [0x0000_0700] and hold in r0
    MOVW r0, #0xCAFE
    MOVT r0, #0xA704
    STR  r0, [r1, #0]

rt4_done:
    B    rt4_done

rt4_fail:
    MOVW r0, #0xDEAD
    MOVT r0, #0xA704
    B    rt4_fail

// Fast FIQ ISR: uses banked R8_fiq (0xF100_0000) without touching User R8!
rt4_fiq_handler:
    MOVW r9, #0x07F0
    MOVW r10, #0
    STR  r10, [r9, #0]        // Clear FIQ doorbell
    ADD  r8, r8, #1           // R8_fiq = 0xF100_0001
    MOVW r9, #0x07E0
    STR  r8, [r9, #0]
    SUBS pc, lr, #4           // Exception return restoring CPSR <= SPSR_fiq!

// Data Abort Handler: verifies DFAR == 0x0000_0600, elevates SPSR_abt to SVC, skips faulting STR
rt4_dabt_handler:
    MRC  p15, #0, r0, c6, c0, #0   // Read DFAR
    MOVW r1, #0x0600
    CMP  r0, r1
    BNE  rt4_fail
    ADD  r12, r12, #1
    MRS  r0, SPSR
    ORR  r0, r0, #0x03
    MSR  SPSR_cxsf, r0
    SUBS pc, lr, #4

rt4_und_handler:
rt4_svc_handler:
    B    rt4_fail

// T32 Interworking Worker
.thumb
    .align 2
thumb_worker:
    MOVS r1, #42
    CMP  r1, #42
    ITE  EQ
    MOVWEQ r0, #0x7777
    MOVWNE r0, #0x0000
    BX   lr
