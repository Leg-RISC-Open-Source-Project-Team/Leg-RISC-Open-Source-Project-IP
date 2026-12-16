#include "../common/rt4_io.h"
#include "gate2.h"

volatile mpu_trap_expect_t g_trap;

extern const uint32_t payload_a32_start[];
extern const uint32_t payload_t32_start[];

/* PMSAv7 DRSR helper: size = 2^(size_exp + 1) */
#define DRSR_MAKE(size_exp, srd_mask, en) \
    ((((uint32_t)(srd_mask) & 0xFFu) << 8) | (((uint32_t)(size_exp) & 0x1Fu) << 1) | ((uint32_t)(en) & 1u))

/* PMSAv7 DRACR AP[2:0] in bits[10:8], XN in bit[12] */
#define AP_NO_ACCESS 0x000u
#define AP_PRIV_RW   0x100u
#define AP_USR_RO    0x200u
#define AP_FULL_RW   0x300u
#define AP_PRIV_RO   0x500u
#define AP_ALL_RO    0x600u
#define DRACR_XN     0x1000u

void gate2_on_trap_ext(uint32_t kind, uint32_t fsr, uint32_t far, uint32_t spsr) {
    g_trap.seen_count++;
    g_trap.last_fsr  = fsr;
    g_trap.last_far  = far;
    g_trap.last_spsr = spsr;

    if (kind != g_trap.expect_kind)  g_trap.err_flags |= 0x01u;
    if (fsr  != g_trap.expect_fsr)   g_trap.err_flags |= 0x02u;
    if (far  != g_trap.expect_far)   g_trap.err_flags |= 0x04u;
    if ((spsr & 0x1Fu) != 0x10u)     g_trap.err_flags |= 0x08u; /* must trap from USR! */
    if (((spsr >> 5) & 1u) != g_trap.expect_thumb) g_trap.err_flags |= 0x10u;

    if (g_trap.check_mem_addr != 0u) {
        uint32_t cur = *(volatile uint32_t *)g_trap.check_mem_addr;
        if (cur != g_trap.check_mem_val) g_trap.err_flags |= 0x20u;
    }

    /* Privileged dynamic MPU repair so returning to fault_PC re-executes cleanly! */
    uint32_t bar, sr, acr;
    mpu_get_region(g_trap.fix_rgn, &bar, &sr, &acr);
    if (g_trap.fix_drsr  != 0xFFFFFFFFu) sr  = g_trap.fix_drsr;
    if (g_trap.fix_dracr != 0xFFFFFFFFu) acr = g_trap.fix_dracr;
    mpu_set_region(g_trap.fix_rgn, bar, sr, acr);
}

void gate2_on_trap(uint32_t kind, uint32_t fsr, uint32_t far, uint32_t spsr) {
    g_trap.seen_count++;
    g_trap.last_fsr  = fsr;
    g_trap.last_far  = far;
    g_trap.last_spsr = spsr;
    if (kind != g_trap.expect_kind) g_trap.err_flags |= 0x01u;
    if ((spsr & 0x1Fu) != 0x10u)    g_trap.err_flags |= 0x08u;
}

static void arm_expect(uint32_t kind, uint32_t fsr, uint32_t far, uint32_t thumb,
                       uint32_t rgn, uint32_t new_sr, uint32_t new_acr,
                       uint32_t chk_addr, uint32_t chk_val) {
    g_trap.expect_kind    = kind;
    g_trap.expect_fsr     = fsr;
    g_trap.expect_far     = far;
    g_trap.expect_thumb   = thumb;
    g_trap.fix_rgn        = rgn;
    g_trap.fix_drsr       = new_sr;
    g_trap.fix_dracr      = new_acr;
    g_trap.check_mem_addr = chk_addr;
    g_trap.check_mem_val  = chk_val;
    g_trap.seen_count     = 0;
    g_trap.err_flags      = 0;
}

void gate2_main(void) {
    int fail = 0;
    rt4_printf("=== [GATE 2] RT4 CP15 8-Region PMSAv7 MPU Fault & Recovery Verification ===\n");

    /* 1. Verify MPUIR & 8-Region CP15 Register Readback */
    uint32_t mpuir = cp15_read_mpuir();
    rt4_printf("[1] CP15 MPUIR = 0x%08x (DREGION=%u)\n", mpuir, (mpuir >> 8) & 0xFFu);
    if (((mpuir >> 8) & 0xFFu) != 8u) fail++;

    /* Configure all 8 PMSAv7 regions in overlapping priority hierarchy (7 > 6 > ... > 0):
     * R0: 0x0000_0000, 4 GB   (SIZE=31), AP=PRIV_RW (Priv MMIO+TCM, USR default deny)
     * R1: 0x0000_0000, 512 KB (SIZE=18), AP=FULL_RW (Overrides R0 for 0..512KB code/stack)
     * R2: 0x0008_0000, 32 KB  (SIZE=14), AP=PRIV_RW (Arena base 0x80000..0x87FFF: Priv-only)
     * R3: 0x0008_0000, 16 KB  (SIZE=13), AP=FULL_RW (Overrides R2 on 0x80000..0x83FFF -> USR RW)
     * R4: 0x0008_1000, 4 KB   (SIZE=11), AP=USR_RO  (Overrides R3 on 0x81000..0x81FFF -> USR RO)
     * R5: 0x0008_1400, 1 KB   (SIZE=9),  AP=FULL_RW, SRD=0x04 (Subregion 2 [0x81480..0x814FF] disabled -> falls back to R4 RO!)
     * R6: 0x0008_2000, 4 KB   (SIZE=11), AP=PRIV_RW (Overrides R3 on 0x82000..0x82FFF -> Priv-only vault)
     * R7: 0x0008_3000, 4 KB   (SIZE=11), AP=FULL_RW | XN (Overrides R3 on 0x83000..0x83FFF -> Data RW, Execute-Never!)
     */
    mpu_set_region(0, 0x00000000u, DRSR_MAKE(31, 0x00, 1), AP_PRIV_RW);
    mpu_set_region(1, 0x00000000u, DRSR_MAKE(18, 0x00, 1), AP_FULL_RW);
    mpu_set_region(2, 0x00080000u, DRSR_MAKE(14, 0x00, 1), AP_PRIV_RW);
    mpu_set_region(3, 0x00080000u, DRSR_MAKE(13, 0x00, 1), AP_FULL_RW);
    mpu_set_region(4, 0x00081000u, DRSR_MAKE(11, 0x00, 1), AP_USR_RO);
    mpu_set_region(5, 0x00081400u, DRSR_MAKE(9,  0x02, 1), AP_FULL_RW);
    mpu_set_region(6, 0x00082000u, DRSR_MAKE(11, 0x00, 1), AP_PRIV_RW);
    mpu_set_region(7, 0x00083000u, DRSR_MAKE(11, 0x00, 1), AP_FULL_RW | DRACR_XN);

    for (uint32_t r = 0; r < 8; r++) {
        uint32_t b, s, a;
        mpu_get_region(r, &b, &s, &a);
        if ((s & 1u) != 1u) fail++;
    }

    /* Seed arena test words while in privileged SVC mode */
    *(volatile uint32_t *)0x00081008u = 0xCAFE0004u;
    *(volatile uint32_t *)0x00081484u = 0xCAFE0524u;
    *(volatile uint32_t *)0x00082010u = 0x5EC06666u;
    *(volatile uint32_t *)0x00082014u = 0x5EC07777u;
    *(volatile uint32_t *)0x00084000u = 0x5EC02222u;
    *(volatile uint32_t *)0x00090000u = 0xBACC9000u;

    /* Enable PMSAv7 MPU (SCTLR.M=1, SCTLR.BR=1) */
    cp15_write_sctlr((1u << 17) | 1u);

    /* 2. USR CP15 Access Protection + Positive Priority Override Checks */
    arm_expect(1, 0, 0, 0, 0, 0xFFFFFFFFu, 0xFFFFFFFFu, 0, 0);
    enter_usr_mode();
    uint32_t mrc_ret = usr_try_mrc_sctlr();

    /* Positive checks in USR mode (must NOT fault!): */
    *(volatile uint32_t *)0x00080000u = 0x33330000u; /* R3 (RW) > R2 (Priv) */
    uint32_t v_r3  = *(volatile uint32_t *)0x00080000u;
    uint32_t v_r4  = *(volatile uint32_t *)0x00081008u; /* R4 RO read allowed */
    *(volatile uint32_t *)0x00081400u = 0x55551400u; /* R5 (RW) > R4 (RO) in enabled subregion 0 */
    uint32_t v_r5  = *(volatile uint32_t *)0x00081400u;
    /* R7 has XN=1, AP=FULL_RW: USR data writes of code payloads into 0x83000/0x83040 MUST succeed! */
    volatile uint32_t *p_a32 = (volatile uint32_t *)0x00083000u;
    p_a32[0] = payload_a32_start[0];
    p_a32[1] = payload_a32_start[1];
    volatile uint32_t *p_t32 = (volatile uint32_t *)0x00083040u;
    p_t32[0] = payload_t32_start[0];
    p_t32[1] = payload_t32_start[1];
    p_t32[2] = payload_t32_start[2];
    elevate_sys_mode();

    if (g_trap.seen_count != 1u || g_trap.err_flags != 0u || mrc_ret != 0x77u ||
        v_r3 != 0x33330000u || v_r4 != 0xCAFE0004u || v_r5 != 0x55551400u) {
        rt4_printf("[FAIL] Step 2 positive/CP15 checks: seen=%u err=0x%x v3=%x v4=%x v5=%x\n",
                   g_trap.seen_count, g_trap.err_flags, v_r3, v_r4, v_r5);
        fail++;
    } else {
        rt4_printf("[2] Positive 8-region priority (R7/R5/R4/R3 > R2 > R1 > R0) & USR CP15 UND: PASS\n");
    }

    /* 3. XN Execute-Never Prefetch Abort in A32 + Dynamic CP15 Repair + Re-execution */
    arm_expect(2, 0x0000000Du, 0x00083000u, 0u, 7u, 0xFFFFFFFFu, AP_FULL_RW, 0, 0);
    enter_usr_mode();
    uint32_t x_a32 = call_addr_r0(0x00083000u, 0x1000u);
    elevate_sys_mode();
    rt4_printf("[3] USR A32 XN Prefetch Abort @0x%08x: IFSR=0x%08x IFAR=0x%08x LR=0x%08x ret=0x%x -> %s\n",
               0x00083000u, g_trap.last_fsr, g_trap.last_far, g_trap.last_lr, x_a32,
               (g_trap.seen_count == 1u && g_trap.err_flags == 0u && x_a32 == 0x1077u) ? "PASS" : "FAIL");
    if (g_trap.seen_count != 1u || g_trap.err_flags != 0u || x_a32 != 0x1077u) fail++;

    /* 4. XN Execute-Never Prefetch Abort in T32 Thumb-2 + Dynamic CP15 Repair + Re-execution */
    mpu_set_region(7, 0x00083000u, DRSR_MAKE(11, 0x00, 1), AP_FULL_RW | DRACR_XN);
    arm_expect(2, 0x0000000Du, 0x00083040u, 1u, 7u, 0xFFFFFFFFu, AP_FULL_RW, 0, 0);
    enter_usr_mode();
    uint32_t x_t32 = call_addr_r0(0x00083041u, 0x20u); /* bit0=1 interworks to Thumb @0x83040! */
    elevate_sys_mode();
    rt4_printf("[4] USR T32 XN Prefetch Abort @0x%08x: IFSR=0x%08x IFAR=0x%08x SPSR.T=%u ret=0x%x -> %s\n",
               0x00083040u, g_trap.last_fsr, g_trap.last_far, (g_trap.last_spsr >> 5) & 1u, x_t32,
               (g_trap.seen_count == 1u && g_trap.err_flags == 0u && x_t32 == 0x5432u) ? "PASS" : "FAIL");
    if (g_trap.seen_count != 1u || g_trap.err_flags != 0u || x_t32 != 0x5432u) fail++;

    /* 5. USR Write to Read-Only Region 4 (AP=010) -> Data Abort (DFSR=0x80D) -> Fix -> Re-execute STR */
    arm_expect(3, 0x0000080Du, 0x00081008u, 0u, 4u, 0xFFFFFFFFu, AP_FULL_RW, 0x00081008u, 0xCAFE0004u);
    enter_usr_mode();
    *(volatile uint32_t *)0x00081008u = 0xABCD4444u;
    uint32_t after_r4 = *(volatile uint32_t *)0x00081008u;
    elevate_sys_mode();
    rt4_printf("[5] USR RO Write Data Abort @0x%08x: DFSR=0x%08x DFAR=0x%08x resumed_val=0x%08x -> %s\n",
               0x00081008u, g_trap.last_fsr, g_trap.last_far, after_r4,
               (g_trap.seen_count == 1u && g_trap.err_flags == 0u && after_r4 == 0xABCD4444u) ? "PASS" : "FAIL");
    if (g_trap.seen_count != 1u || g_trap.err_flags != 0u || after_r4 != 0xABCD4444u) fail++;

    /* 6. Subregion Disable (SRD) Hole in Region 5 Falling Back to Region 4 RO -> Data Abort -> Enable SRD -> Resume */
    mpu_set_region(4, 0x00081000u, DRSR_MAKE(11, 0x00, 1), AP_USR_RO);
    arm_expect(3, 0x0000080Du, 0x00081484u, 0u, 5u, DRSR_MAKE(9, 0x00, 1), 0xFFFFFFFFu, 0x00081484u, 0xCAFE0524u);
    enter_usr_mode();
    *(volatile uint32_t *)0x00081484u = 0x55AA1484u;
    uint32_t after_srd = *(volatile uint32_t *)0x00081484u;
    elevate_sys_mode();
    rt4_printf("[6] PMSAv7 SRD Carve-out Data Abort @0x%08x: DFSR=0x%08x DFAR=0x%08x resumed_val=0x%08x -> %s\n",
               0x00081484u, g_trap.last_fsr, g_trap.last_far, after_srd,
               (g_trap.seen_count == 1u && g_trap.err_flags == 0u && after_srd == 0x55AA1484u) ? "PASS" : "FAIL");
    if (g_trap.seen_count != 1u || g_trap.err_flags != 0u || after_srd != 0x55AA1484u) fail++;

    /* 7. USR Read from Privileged-Only Region 6 (AP=001) -> Data Abort (WnR=0, DFSR=0x00D) -> Upgrade to RO -> Resume */
    arm_expect(3, 0x0000000Du, 0x00082010u, 0u, 6u, 0xFFFFFFFFu, AP_USR_RO, 0, 0);
    enter_usr_mode();
    uint32_t priv_rd = *(volatile uint32_t *)0x00082010u;
    elevate_sys_mode();
    rt4_printf("[7] USR Priv-Only Read Data Abort @0x%08x: DFSR=0x%08x DFAR=0x%08x read=0x%08x -> %s\n",
               0x00082010u, g_trap.last_fsr, g_trap.last_far, priv_rd,
               (g_trap.seen_count == 1u && g_trap.err_flags == 0u && priv_rd == 0x5EC06666u) ? "PASS" : "FAIL");
    if (g_trap.seen_count != 1u || g_trap.err_flags != 0u || priv_rd != 0x5EC06666u) fail++;

    /* 8. USR Thumb-2 STR to Region 6 (now USR_RO) -> Data Abort from Thumb -> Upgrade to RW -> Resume Thumb STR! */
    arm_expect(3, 0x0000080Du, 0x00082014u, 1u, 6u, 0xFFFFFFFFu, AP_FULL_RW, 0x00082014u, 0x5EC07777u);
    enter_usr_mode();
    thumb_write32(0x00082014u, 0x7320BEEFu);
    uint32_t priv_wr = *(volatile uint32_t *)0x00082014u;
    elevate_sys_mode();
    rt4_printf("[8] USR T32 Write Data Abort @0x%08x: DFSR=0x%08x DFAR=0x%08x SPSR.T=%u val=0x%08x -> %s\n",
               0x00082014u, g_trap.last_fsr, g_trap.last_far, (g_trap.last_spsr >> 5) & 1u, priv_wr,
               (g_trap.seen_count == 1u && g_trap.err_flags == 0u && priv_wr == 0x7320BEEFu) ? "PASS" : "FAIL");
    if (g_trap.seen_count != 1u || g_trap.err_flags != 0u || priv_wr != 0x7320BEEFu) fail++;

    /* 9. USR Unmapped Background Fault (R0 disabled, SCTLR.BR=1 allows Priv only) -> DFSR=0x00000000 -> Re-enable R0 -> Resume */
    mpu_set_region(0, 0x00000000u, 0u, AP_NO_ACCESS);
    arm_expect(3, 0x00000000u, 0x00090000u, 0u, 0u, DRSR_MAKE(31, 0x00, 1), AP_FULL_RW, 0, 0);
    enter_usr_mode();
    uint32_t bg_rd = *(volatile uint32_t *)0x00090000u;
    elevate_sys_mode();
    rt4_printf("[9] USR Unmapped Background Fault @0x%08x: DFSR=0x%08x DFAR=0x%08x read=0x%08x -> %s\n",
               0x00090000u, g_trap.last_fsr, g_trap.last_far, bg_rd,
               (g_trap.seen_count == 1u && g_trap.err_flags == 0u && bg_rd == 0xBACC9000u) ? "PASS" : "FAIL");
    if (g_trap.seen_count != 1u || g_trap.err_flags != 0u || bg_rd != 0xBACC9000u) fail++;

    cp15_write_sctlr(0u);
    rt4_printf("=== [GATE 2] %s (failures=%d) ===\n", fail == 0 ? "PASS" : "FAIL", fail);
    rt4_exit((uint32_t)fail);
}
