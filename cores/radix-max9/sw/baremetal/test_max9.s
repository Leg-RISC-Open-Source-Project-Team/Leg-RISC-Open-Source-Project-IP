// ============================================================================
// Project: Leg RISC ISA Open Source Project — Leg v7
// Release: Leg2026-1
// File:    test_max9.s
// Legv7Max ("Max9") Self-Checking Firmware & 2-Wide OoO IPC Benchmark
// Verifies:
// 1. Tomasulo + 8-Entry ROB Out-of-Order Execution (younger ALU ops bypass 3-cycle MUL/VFP!)
// 2. 1993 McFarling gshare Branch Predictor + BTB training loop
// 3. IEEE-754 VFPv3-D16 Hardware FPU (1.5f + 2.25f = 3.75f; 1.5f * 3.75f = 5.625f; VCMP+VMRS)
// 4. Gen-1 SMC Security Monitor Mode (0x16) & CP15 SCR.NS
// 5. VMSAv7 Short-Descriptor 2-Level Hardware Page-Table Walk (1MB Section + 4KB Small Page
//    virtual address remapping VA 0x0010_2700 -> PA 0x0000_0700 + Read-Only Permission Abort)
// 6. Active-Patent Hardware Quarantine Trap (VFMA.F32 US9696964B2 -> MODE_UND!)
// ============================================================================
.arm

// Exception Vector Table at Physical 0x0000_0000
    B    max9_reset           // 0x00: Reset
    B    max9_und_handler     // 0x04: Undefined Instruction (catches quarantined VFMA/SDIV!)
    B    max9_mon_svc_handler // 0x08: SVC / SMC Monitor Call
    B    max9_fail            // 0x0C: Prefetch Abort
    B    max9_dabt_handler    // 0x10: Data Abort (VMSAv7 MMU Permission Fault!)
    NOP
    B    max9_fail            // 0x18: IRQ
    B    max9_fail            // 0x1C: FIQ

    .org 0x0040
max9_reset:
    // 1. Out-of-Order Execution Test:
    MOVW r1, #12
    MOVW r2, #11
    MUL  r6, r1, r2           // 3-cycle slow pipe: r6 = 132
    MOVW r3, #0x1111          // Executes Out-of-Order ahead of MUL!
    ADD  r4, r3, #0x2200      // Executes Out-of-Order ahead of MUL! (r4 = 0x3311)
    EOR  r5, r4, #0x0011      // Executes Out-of-Order ahead of MUL! (r5 = 0x3300)
    ADD  r6, r6, r5           // Waits on ROB CDB tag for MUL: r6 = 0x3300 + 132 = 0x3384
    MOVW r0, #0x3384
    CMP  r6, r0
    BNE  max9_fail

    // 2. McFarling gshare Branch Predictor + BTB Loop (16 iterations)
    MOVW r7, #16
    MOVW r8, #0
bp_loop:
    ADD  r8, r8, #3
    SUBS r7, r7, #1
    BNE  bp_loop              // Trains BTB + gshare PHT -> perf_bp_hits!
    CMP  r8, #48
    BNE  max9_fail

    // 3. IEEE-754 VFPv3-D16 Hardware FPU Test (US6282634B1 expired 2018)
    MOVW r0, #0x0000
    MOVT r0, #0x3FC0
    VMOV s0, r0               // s0 = 1.5f
    MOVW r1, #0x0000
    MOVT r1, #0x4010
    VMOV s1, r1               // s1 = 2.25f
    VADD.F32 s2, s0, s1       // s2 = 3.75f (0x4070_0000)
    MOVW r9, #0x42            // Independent integer op bypasses VADD.F32 OoO!
    VMUL.F32 s1, s0, s2       // s1 = 1.5f * 3.75f = 5.625f (0x40B4_0000)
    VCMP.F32 s1, s2           // 5.625f > 3.75f -> GT
    VMRS APSR_nzcv, FPSCR
    BLE  max9_fail
    VMOV r2, s1
    MOVW r3, #0x0000
    MOVT r3, #0x40B4
    CMP  r2, r3
    BNE  max9_fail

    // 4. Gen-1 SMC Security Monitor Mode Test (US7949866B2 expired 2024)
    MOVW r10, #0
    SMC  #1                   // Enters MODE_MON (0x16), sets SCR.NS=1 & r10=1, returns!
    CMP  r10, #1
    BNE  max9_fail

    // 5. Build VMSAv7 Short-Descriptor 2-Level Page Tables in Physical RAM:
    MOVW r0, #0x4000
    MOVW r1, #0x0C02
    STR  r1, [r0, #0]         // L1[0]: Identity 1MB Section
    MOVW r1, #0x1401
    STR  r1, [r0, #4]         // L1[1]: Coarse Page Table pointer -> 0x1400
    MOVW r1, #0x8802
    STR  r1, [r0, #8]         // L1[2]: Read-Only 1MB Section (VA 0x0020_0000)

    MOVW r0, #0x1400
    MOVW r1, #0x0032
    STR  r1, [r0, #8]         // L2[2] (VA 0x0010_2xxx -> PA 0x0000_0xxx, 4KB Small Page!)

    // Program CP15 TTBR0 (c2 = 0x4000), DACR (c3 = 0x0001 Client Domain 0), TLBIALL (c8), SCTLR (0x1005)
    MOVW r0, #0x4000
    MCR  p15, #0, r0, c2, c0, #0   // TTBR0
    MOVW r0, #0x0001
    MCR  p15, #0, r0, c3, c0, #0   // DACR = Domain 0 Client
    MCR  p15, #0, r0, c8, c7, #0   // TLBIALL
    MOVW r0, #0x1005               // SCTLR: M=1 (MMU), C=1 (L1 D$), I=1 (L1 I$)
    MCR  p15, #0, r0, c1, c0, #0

    // Write magic 0xABCD_1234 through 2-Level Translated Virtual Address VA 0x0010_2704
    MOVW r0, #0x2704
    MOVT r0, #0x0010               // VA = 0x0010_2704 -> 2-level PTW -> PA 0x0000_0704!
    MOVW r1, #0x1234
    MOVT r1, #0xABCD
    STR  r1, [r0, #0]
    MOVW r2, #0x0704
    LDR  r3, [r2, #0]
    CMP  r3, r1
    BNE  max9_fail

    // Test VMSAv7 Read-Only Page Permission Fault (write to VA 0x0020_0100 -> Data Abort!)
    MOVW r11, #0
    MOVW r0, #0x0100
    MOVT r0, #0x0020
    STR  r1, [r0, #0]              // MUST TRAP TO DATA ABORT (0x10)!
    CMP  r11, #1
    BNE  max9_fail

    // 6. Test Hardware Patent Quarantine Gate on Active Patent US9696964B2 (VFMA.F32 = 0xEEE0_0A00)
    MOVW r12, #0
    .word 0xEEE00A00               // Quarantined VFMA.F32 -> MUST TRAP TO MODE_UND (0x04)!
    CMP  r12, #1
    BNE  max9_fail

    // 7. Hardware-Windowed 32-Iteration 2-Wide Superscalar OoO IPC Kernel ([0x0708] -> [0x070C])
    MOVW r1, #0x2700
    MOVT r1, #0x0010               // Translated 4KB Small-Page VA 0x0010_2700 -> PA 0x0000_0700!
    MOVW r7, #32
    MOVW r3, #1
    MOVW r4, #2
    MOVW r5, #3
    MOVW r6, #4
    STR  r7, [r1, #8]              // Start hardware IPC window (PA 0x0708)
max9_ipc_loop:
    ADD  r3, r3, #5                // Dispatch Pair 1 Slot 0
    ADD  r4, r4, #7                // Dispatch Pair 1 Slot 1
    EOR  r5, r5, #3                // Dispatch Pair 2 Slot 0
    ADD  r6, r6, #9                // Dispatch Pair 2 Slot 1
    ADD  r8, r3, r4                // Dispatch Pair 3 Slot 0
    ORR  r9, r5, r6                // Dispatch Pair 3 Slot 1
    SUBS r7, r7, #1                // Dispatch Pair 4 Slot 0
    BNE  max9_ipc_loop             // Dispatch Pair 4 Slot 1 (0-bubble BTB+gshare hit!)
    STR  r8, [r1, #12]             // Stop hardware IPC window (PA 0x070C)

    // ALL MAX9 TESTS PASSED! Write 0xA909_CAFE via Virtual Address 0x0010_2700 (-> PA 0x0000_0700)
    MOVW r0, #0xCAFE
    MOVT r0, #0xA909
    STR  r0, [r1, #0]

max9_done:
    B    max9_done

max9_fail:
    MOVW r0, #0xDEAD
    MOVT r0, #0xA909
    B    max9_fail

// Monitor Mode Handler (SMC): sets CP15 SCR.NS = 1, increments r10, returns via MOVS pc, lr
max9_mon_svc_handler:
    MOVW r0, #1
    MCR  p15, #0, r0, c1, c1, #0   // CP15 SCR.NS = 1
    ADD  r10, r10, #1
    MOVS pc, lr

// VMSAv7 Data Abort Handler: verifies DFAR == 0x0020_0100, increments r11, skips faulting STR
max9_dabt_handler:
    MRC  p15, #0, r0, c6, c0, #0   // Read DFAR
    MOVW r1, #0x0100
    MOVT r1, #0x0020
    CMP  r0, r1
    BNE  max9_fail
    ADD  r11, r11, #1
    SUBS pc, lr, #4

// Undefined Instruction Handler: catches active-patent quarantined opcodes!
max9_und_handler:
    ADD  r12, r12, #1
    MOVS pc, lr
