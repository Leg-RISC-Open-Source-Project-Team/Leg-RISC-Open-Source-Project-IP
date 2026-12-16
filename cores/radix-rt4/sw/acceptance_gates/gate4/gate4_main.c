#include "../common/rt4_io.h"

extern const uint32_t _fiq_first_insn[];
uint32_t gate4_read_fiq_r8(void);
uint32_t gate4_heavy_mem_alu_workload(uint32_t *buf, uint32_t *out_iters);

static uint32_t g_buf[32] __attribute__((aligned(8)));

static uint32_t run_golden_quiet(uint32_t iters) {
    uint32_t buf[32] __attribute__((aligned(8)));
    for (int i = 0; i < 32; i++) buf[i] = (uint32_t)(0x10203040u + i * 0x1111u);
    uint32_t r7 = 0x9E3779B9u;
    extern uint32_t gate4_thumb_burst(uint32_t acc, uint32_t *buf);
    for (uint32_t r6 = 0; r6 < iters; r6++) {
        uint32_t r0 = buf[0];
        r7 += 0x11u;
        uint32_t r1 = buf[1];
        uint32_t r2 = r0 ^ ((r7 >> 7) | (r7 << 25));
        int64_t s = (int64_t)(int32_t)r2 + (int64_t)(int32_t)r1;
        uint32_t r3 = (s > 2147483647LL) ? 0x7FFFFFFFu : ((s < -2147483648LL) ? 0x80000000u : (uint32_t)s);
        r7 = r3 * r0 + r7;
        buf[2] = r7;
        r2 = r7 + ((r3 >> 8) & 0xFFu);
        uint32_t r8 = r2;
        uint32_t r9 = r7 ^ 0x5A00u;
        buf[4] = r8; buf[5] = r9;
        uint32_t r10 = buf[4], r11 = buf[5];
        r7 ^= r10;
        r7 += r11;
        r0 = r7;
        r1 = r7 ^ r6;
        r2 = r0 + r1;
        r3 = r2 ^ 0xA5u;
        buf[0] = r0; buf[1] = r1; buf[2] = r2; buf[3] = r3;
        r8 = buf[0]; r11 = buf[3];
        r7 += r8;
        r7 ^= r11;
        r7 = gate4_thumb_burst(r7, buf);
    }
    return r7;
}

void gate4_main(void) {
    rt4_printf("=== [GATE 4] RT4 Worst-Case FIQ Latency (WCET / Jitter) >=10,000 Samples ===\n");
    for (int i = 0; i < 32; i++) g_buf[i] = (uint32_t)(0x10203040u + i * 0x1111u);

    uint32_t iters = 0;
    uint32_t c0 = MMIO_CYC;
    uint32_t live_sum = gate4_heavy_mem_alu_workload(g_buf, &iters);
    uint32_t c1 = MMIO_CYC;

    uint32_t fiq_hw  = MMIO_FIQ_CNT;
    uint32_t fiq_sw  = gate4_read_fiq_r8();
    uint32_t exp_sum = run_golden_quiet(iters);

    int fail = 0;
    if (fiq_sw < 10000u) fail++;
    if (live_sum != exp_sum) fail++;
    if (fiq_hw < fiq_sw || (fiq_hw - fiq_sw) > 1u) fail++;

    rt4_printf("[Gate 4] Probe Address       : 0x%08x (First FIQ Handler insn @ vector 0x1C)\n",
               (uint32_t)(uintptr_t)_fiq_first_insn);
    rt4_printf("[Gate 4] Foreground Workload : %u A32+T32 LDR/STR/LDRD/STRD/LDM/STM/UDIV/DSP loops in %u cycles\n",
               iters, c1 - c0);
    rt4_printf("[Gate 4] FIQs Retired        : %u (TB asserted=%u)\n", fiq_sw, fiq_hw);
    rt4_printf("[Gate 4] Workload Checksum   : 0x%08x (golden 0x%08x)\n", live_sum, exp_sum);
    rt4_printf("=== [GATE 4] %s (failures=%d) ===\n", fail == 0 ? "PASS" : "FAIL", fail);
    rt4_exit((uint32_t)fail);
}
