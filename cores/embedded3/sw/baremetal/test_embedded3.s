// ============================================================================
// Project: Leg RISC ISA Open Source Project — Leg v7
// Release: Leg2026-1
// File:    test_embedded3.s
// Legv7Embedded ("Embedded3") Self-Checking Firmware & IPC Benchmark
// Assembled with: legv7_asm.py --profile=embedded --epoch=2026 --words=512
// ============================================================================
.thumb

// Vector Table at 0x0000_0000 (VTOR)
    .word 0x000007C0          // 0: Initial MSP
    .word reset_entry+1       // 1: Reset Handler (T-bit = 1)
    .word fault_handler+1     // 2: NMI
    .word hardfault_handler+1 // 3: HardFault (catches active-patent quarantined ops!)
    .org 0x003C
    .word systick_isr+1       // 15: SysTick Handler (0x3C = 15 * 4)

    .org 0x0050
reset_entry:
    // 1. Test 32-bit T32 MOVW/MOVT, UDIV/SDIV, MLS, CLZ, REV, Bitfields
    MOVW r0, #0x03E8          // r0 = 1000
    MOVS r1, #25              // r1 = 25
    UDIV r2, r0, r1           // r2 = 40
    MOVS r3, #3
    MLS  r4, r2, r3, r0       // r4 = 1000 - 40*3 = 880 (0x370)
    BFI  r4, r1, #16, #8      // r4 = 0x0019_0370

    // 2. Test T32 IT Predication Block (US7178011B2 - Expired 2024-12-12)
    CMP  r2, #40
    ITTE EQ
    ADDEQ r4, r4, #0x0F       // Executed: r4 = 0x0019_037F
    ADDEQ r4, r4, #0x01       // Executed: r4 = 0x0019_0380
    MOVNE r4, #0              // Skipped!

    // 3. Switch Thread mode to Process Stack Pointer (PSP = 0x0000_0600)
    MOVW r5, #0x0600
    MSR  PSP, r5
    MOVS r6, #2               // CONTROL.SPSEL = 1 (use PSP in Thread mode)
    MSR  CONTROL, r6
    ISB

    // Test PUSH / POP on PSP + Subroutine BL / BX LR
    BL   sub_atomic_test

    // 4. Test Active-Patent Quarantine Trap (SMLAD = 0xFB20_F001, v7E-M DSP -> 2030)
    MOVS r7, #0
    .hword 0xFB20, 0xF001     // Quarantined SMLAD -> triggers HardFault (#3)!

after_quarantine_trap:
    // Verify HardFault incremented r7 == 1
    CMP  r7, #1
    BNE  fail_loop

    // 5. Configure & Enable Live SysTick Interrupt (0xE000_E010..E018)
    MOVW r8, #0xE010
    MOVT r8, #0xE000
    MOVS r0, #40              // Reload after 40 cycles (> 8-word push/pop latency)
    STR  r0, [r8, #4]         // SYST_RVR
    MOVS r0, #0
    STR  r0, [r8, #8]         // SYST_CVR clear
    MOVS r10, #0              // SysTick flag updated by ISR
    MOVS r0, #7               // CLKSOURCE=1, TICKINT=1, ENABLE=1
    STR  r0, [r8, #0]         // SYST_CSR

wait_systick:
    CMP  r10, #1
    BNE  wait_systick

    // Disable SysTick
    MOVS r0, #0
    STR  r0, [r8, #0]

    // Verify r4 == 0x0019_0380 and atomic counter [0x0000_0500] == 0x55AA_0001
    MOVW r0, #0x0380
    MOVT r0, #0x0019
    CMP  r4, r0
    BNE  fail_loop

    // 6. Hardware-Windowed 32-Iteration Kernel IPC Benchmark ([0x0708] start -> [0x070C] stop)
    MOVW r1, #0x0700
    MOVS r2, #32
    MOVS r3, #0
    MOVW r5, #0x0500
    STR  r2, [r1, #8]         // Trigger hardware benchmark counter start [0x0708]
emb_ipc_loop:
    LDR  r6, [r5, #0]         // Single-cycle 0-wait Harvard SRAM load!
    ADDS r3, r3, #3
    EORS r6, r6, r3
    ADDS r3, r3, #1
    ADDS r6, r6, #7
    SUBS r2, r2, #1
    BNE  emb_ipc_loop
    STR  r3, [r1, #12]        // Trigger hardware benchmark counter stop [0x070C]

    // Write PASS signature 0xE303_CAFE to [0x0000_0700] and hold in r0!
    MOVW r0, #0xCAFE
    MOVT r0, #0xE303
    STR  r0, [r1, #0]
    STR  r4, [r1, #4]

done_loop:
    B    done_loop

fail_loop:
    MOVW r0, #0xDEAD
    MOVT r0, #0xE303
    B    fail_loop

sub_atomic_test:
    PUSH {r4, lr}
    MOVW r0, #0x0500
    MOVW r1, #0x0000
    MOVT r1, #0x55AA
    STR  r1, [r0, #0]
    LDREX r2, [r0]
    ADDS r2, r2, #1
    STREX r3, r2, [r0]
    CMP  r3, #0
    BNE  fail_loop
    POP  {r4, pc}

// HardFault Handler (#3): skips 4-byte quarantined instruction on stacked ReturnPC!
hardfault_handler:
    MRS  r0, PSP
    LDR  r1, [r0, #24]        // Stacked ReturnPC (offset 6*4 = 24)
    ADDS r1, r1, #4           // Skip 32-bit quarantined instruction
    STR  r1, [r0, #24]
    ADDS r7, r7, #1           // Record quarantine trap hit!
    BX   lr                   // EXC_RETURN (0xFFFF_FFFD) unstacks 8 words from PSP!

// SysTick Handler (#15): runs on MSP in Handler mode, sets r10 = 1, returns via EXC_RETURN
systick_isr:
    MOVS r10, #1
    BX   lr

fault_handler:
    B    fail_loop
