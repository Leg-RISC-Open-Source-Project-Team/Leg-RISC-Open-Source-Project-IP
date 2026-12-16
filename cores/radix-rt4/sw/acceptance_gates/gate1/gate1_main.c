#include "../common/rt4_io.h"
#include "gate1.h"

volatile gate1_stats_t g_gate1_stats;

static inline uint32_t ror32(uint32_t v, uint32_t s) {
    return (v >> s) | (v << (32u - s));
}

static uint32_t golden_usr_loop(uint32_t rounds) {
    uint32_t acc = 0x12345678u;
    for (uint32_t r = 0; r < rounds; r++) {
        uint32_t lz = (acc == 0u) ? 32u : (uint32_t)__builtin_clz(acc);
        uint32_t ext = lz + ((acc >> 8) & 0xFFu);
        acc = ext * 0x45D9u + acc;
        acc ^= (r << 7);
        acc = ror32(acc, 13u);
        acc = gate1_thumb_step_pure(acc, r);
    }
    return acc;
}

void gate1_main(void) {
    rt4_printf("=== [GATE 1] RT4 7-Mode Banked Regs & FIQ>IRQ>SVC>USR Preemption Torture ===\n");

    uint32_t dump[32];
    for (int i = 0; i < 32; i++) dump[i] = 0;
    uint32_t err_7m = gate1_test_7mode_isolation(dump);

    int fail = 0;
    if (err_7m != 0) {
        rt4_printf("[FAIL] USR isolation bitmap = 0x%08x\n", err_7m);
        fail++;
    }

    const uint32_t exp_usr[7] = {
        0x1F085508u, 0x1F095509u, 0x1F0A550Au, 0x1F0B550Bu, 0x1F0C550Cu,
        0x000B0100u, 0x100E770Eu
    };
    for (int i = 0; i < 7; i++) {
        if (dump[i] != exp_usr[i]) {
            rt4_printf("[FAIL] STM^ USR reg[%d] got 0x%08x exp 0x%08x\n", i + 8, dump[i], exp_usr[i]);
            fail++;
        }
    }
    if (dump[8] != 0x130ECC0Eu || dump[9] != 0x300001DFu) {
        rt4_printf("[FAIL] SVC LR/SPSR got 0x%08x / 0x%08x\n", dump[8], dump[9]);
        fail++;
    }
    const uint32_t exp_fiq[8] = {
        0x1108AA08u, 0x1109AA09u, 0x110AAA0Au, 0x110BAA0Bu, 0x110CAA0Cu,
        0x000B4000u, 0x110EAA0Eu, 0xA00001D0u
    };
    for (int i = 0; i < 8; i++) {
        if (dump[10 + i] != exp_fiq[i]) {
            rt4_printf("[FAIL] FIQ bank[%d] got 0x%08x exp 0x%08x\n", i, dump[10 + i], exp_fiq[i]);
            fail++;
        }
    }
    if (dump[18] != 0x000B8000u || dump[19] != 0x120EBB0Eu || dump[20] != 0x600001D3u) { fail++; rt4_printf("[FAIL] IRQ bank\n"); }
    if (dump[21] != 0x000BC000u || dump[22] != 0x170EDD0Eu || dump[23] != 0x900001D2u) { fail++; rt4_printf("[FAIL] ABT bank\n"); }
    if (dump[24] != 0x000C0000u || dump[25] != 0x1B0EEE0Eu || dump[26] != 0x500001D7u) { fail++; rt4_printf("[FAIL] UND bank\n"); }
    if (dump[27] != 0x000B0100u || dump[28] != 0x100E770Eu) { fail++; rt4_printf("[FAIL] SYS==USR shared SP/LR\n"); }

    rt4_printf("[Phase 1] 7-Mode Banked GPR (R8-R14_fiq, 6x SP/LR, 5x SPSR, STM^) checks: %s\n",
               fail == 0 ? "PASS (0 crosstalk)" : "FAIL");

    const uint32_t ROUNDS = 400u;
    uint32_t c0 = MMIO_CYC;
    gate1_run_nested_torture(ROUNDS);
    uint32_t c1 = MMIO_CYC;

    uint32_t exp_acc = golden_usr_loop(ROUNDS);
    uint32_t fn = g_gate1_stats.fiq_total;
    uint32_t exp_r8 = 0xF1080000u + fn;
    uint32_t exp_r9 = 0xF1091357u;
    for (uint32_t i = 1; i <= fn; i++) {
        exp_r9 = (0xF1080000u + i) ^ ror32(exp_r9, 27u);
    }

    rt4_printf("[Phase 2] Nested Preemption Torture (%u USR A32+T32 rounds in %u cycles):\n", ROUNDS, c1 - c0);
    rt4_printf("  FIQ total = %u  (FIQ>IRQ: %u, FIQ>SVC: %u, FIQ>USR: %u, err=%u)\n",
               g_gate1_stats.fiq_total, g_gate1_stats.fiq_in_irq,
               g_gate1_stats.fiq_in_svc, g_gate1_stats.fiq_in_usr, g_gate1_stats.fiq_err);
    rt4_printf("  IRQ total = %u  (IRQ>SVC: %u, IRQ>USR: %u, err=%u)\n",
               g_gate1_stats.irq_total, g_gate1_stats.irq_in_svc,
               g_gate1_stats.irq_in_usr, g_gate1_stats.irq_err);
    rt4_printf("  SVC total = %u  (from A32: %u, from T32: %u, err=%u)\n",
               g_gate1_stats.svc_total, g_gate1_stats.svc_from_a32,
               g_gate1_stats.svc_from_t32, g_gate1_stats.svc_err);
    rt4_printf("  USR acc   = 0x%08x (golden 0x%08x, err=%u)\n",
               g_gate1_stats.usr_final_acc, exp_acc, g_gate1_stats.usr_err);
    rt4_printf("  FIQ R8/R9 = 0x%08x / 0x%08x (golden 0x%08x / 0x%08x, SP_fiq=0x%08x)\n",
               g_gate1_stats.fiq_final_r8, g_gate1_stats.fiq_final_r9,
               exp_r8, exp_r9, g_gate1_stats.fiq_final_sp);

    if (g_gate1_stats.fiq_err || g_gate1_stats.irq_err || g_gate1_stats.svc_err || g_gate1_stats.usr_err) fail++;
    if (g_gate1_stats.usr_final_acc != exp_acc) fail++;
    if (g_gate1_stats.fiq_final_r8 != exp_r8 || g_gate1_stats.fiq_final_r9 != exp_r9) fail++;
    if (g_gate1_stats.fiq_final_r12 != (exp_r8 ^ 0x5Au) || g_gate1_stats.fiq_final_sp != 0x000EC000u) fail++;
    if (g_gate1_stats.svc_from_a32 != ROUNDS || g_gate1_stats.svc_from_t32 != ROUNDS) fail++;
    if (g_gate1_stats.fiq_in_irq < 30u || g_gate1_stats.fiq_in_svc < 30u ||
        g_gate1_stats.irq_in_svc < 30u || g_gate1_stats.irq_in_usr < 30u) {
        rt4_printf("[FAIL] insufficient nesting coverage!\n");
        fail++;
    }

    rt4_printf("=== [GATE 1] %s (failures=%d) ===\n", fail == 0 ? "PASS" : "FAIL", fail);
    rt4_exit((uint32_t)fail);
}
