#include <stdint.h>

#define SYS_MBOX(k)         (*(volatile uint32_t *)(0x40000000u + ((k) * 4u)))

/* Helper inline assembly for ARM11 MPCore CP15 operations */
static inline uint32_t read_midr(void) {
    uint32_t v; __asm volatile ("mrc p15, 0, %0, c0, c0, 0" : "=r"(v)); return v;
}
static inline uint32_t read_mpidr(void) {
    uint32_t v; __asm volatile ("mrc p15, 0, %0, c0, c0, 5" : "=r"(v)); return v;
}
static inline uint32_t read_cbar(void) {
    uint32_t v; __asm volatile ("mrc p15, 4, %0, c15, c0, 0" : "=r"(v)); return v;
}
static inline void enable_mmu_dcache_smp(uint32_t ttbr0) {
    uint32_t dacr  = 0x55555555u; /* Client domain across all 16 domains */
    uint32_t actlr = (1u << 6) | 1u; /* ACTLR.SMP = 1, FW = 1 */
    uint32_t sctlr;
    __asm volatile ("mcr p15, 0, %0, c2, c0, 0" :: "r"(ttbr0) : "memory");
    __asm volatile ("mcr p15, 0, %0, c3, c0, 0" :: "r"(dacr)  : "memory");
    __asm volatile ("mcr p15, 0, %0, c8, c7, 0" :: "r"(0u)    : "memory"); /* TLBIALL */
    __asm volatile ("mcr p15, 0, %0, c1, c0, 1" :: "r"(actlr) : "memory");
    __asm volatile ("mrc p15, 0, %0, c1, c0, 0" : "=r"(sctlr));
    sctlr |= (1u << 0) | (1u << 2) | (1u << 12); /* M=1 (MMU), C=1 (L1 D$), I=1 */
    __asm volatile ("mcr p15, 0, %0, c1, c0, 0" :: "r"(sctlr) : "memory");
    __asm volatile ("mcr p15, 0, %0, c7, c5, 4" :: "r"(0u)    : "memory"); /* ISB */
}

static inline void arm11_dmb(void) {
    __asm volatile ("mcr p15, 0, %0, c7, c10, 5" :: "r"(0u) : "memory");
}

static inline void atomic_add_u32(volatile uint32_t *ptr, uint32_t val) {
    uint32_t tmp, status;
    do {
        __asm volatile (
            "ldrex %0, [%2]\n"
            "add   %0, %0, %3\n"
            "strex %1, %0, [%2]\n"
            : "=&r"(tmp), "=&r"(status)
            : "r"(ptr), "r"(val)
            : "cc", "memory"
        );
    } while (status != 0u);
}

/* Shared VMSAv6/v7 Page Tables & Coherent Test Structures */
#define L1_PT_BASE          0x20000000u /* 16 KB aligned L1 table (covers 4 GB) */
#define L2_PT_BASE          0x20004400u /* 1 KB aligned L2 table for VA 0x8000_0000..0x800F_FFFF */
#define COHERENT_PA_PAGE    0x20004000u /* Physical 4 KB page mapped at VA 0x8000_0000 */
#define COHERENT_VA_ALIAS   (*(volatile uint32_t *)0x80000000u)

static volatile uint32_t g_online_mask = 0;
static volatile uint32_t g_sgi3_from_c0[4];
static volatile uint32_t g_sgi5_replies_to_c0 = 0;
static volatile uint32_t g_ptimer_ppi29_hits[4];
static volatile uint32_t g_phase = 0;
static volatile uint32_t g_coherent_ack = 0;
static volatile uint32_t g_atomic_counter = 0;
static volatile uint32_t g_done_mask = 0;
static volatile float    g_vfp_partial[4];

void leg11_irq_dispatch(void) {
    uint32_t cbar  = read_cbar();
    uint32_t cid   = read_mpidr() & 3u;
    volatile uint32_t *icciar  = (volatile uint32_t *)(cbar + 0x010Cu);
    volatile uint32_t *icceoir = (volatile uint32_t *)(cbar + 0x0110u);
    volatile uint32_t *icdsgir = (volatile uint32_t *)(cbar + 0x1F00u);
    volatile uint32_t *pt_isr  = (volatile uint32_t *)(cbar + 0x060Cu);

    uint32_t iar    = *icciar;
    uint32_t int_id = iar & 0x3FFu;
    uint32_t src_id = (iar >> 10) & 0x7u;

    if (int_id == 3u && src_id == 0u) {
        g_sgi3_from_c0[cid]++;
        /* Secondary core replies to CPU0 with SGI #5 (TargetList = bit 0 -> CPU0)! */
        *icdsgir = (0u << 24) | (1u << 16) | 5u;
    } else if (int_id == 5u) {
        atomic_add_u32(&g_sgi5_replies_to_c0, 1u);
    } else if (int_id == 29u) {
        *pt_isr = 1u;
        g_ptimer_ppi29_hits[cid]++;
    }
    *icceoir = iar;
}

static void build_vmsa_page_tables(void) {
    volatile uint32_t *l1 = (volatile uint32_t *)L1_PT_BASE;
    volatile uint32_t *l2 = (volatile uint32_t *)L2_PT_BASE;

    for (uint32_t i = 0; i < 1024u; i++) l1[i] = 0u;
    /* Identity-map 0x000_00000 (ROM, non-cached), 0x1F0_00000 (PERIPHBASE, Device),
       0x200_00000 (Coherent Shared RAM, Cacheable C=1, AP=0b11), 0x400_00000 (Mailbox) */
    l1[0x000] = 0x00000000u | (3u << 10) | 0x2u;               /* Section ROM */
    l1[0x1F0] = 0x1F000000u | (3u << 10) | 0x2u;               /* Section PERIPHBASE */
    l1[0x200] = 0x20000000u | (3u << 10) | (1u << 3) | 0x2u;   /* Section Shared RAM (C=1 Cacheable!) */
    l1[0x400] = 0x40000000u | (3u << 10) | 0x2u;               /* Section Mailbox */

    /* Map VA 0x8000_0000 via 2-Level L1 Coarse Table -> L2 4KB Small Page -> PA 0x2000_4000 (C=1 Cacheable!) */
    for (uint32_t j = 0; j < 256u; j++) l2[j] = 0u;
    l2[0]     = COHERENT_PA_PAGE | (3u << 4) | (1u << 3) | 0x2u; /* 4KB Small Page, AP=11, C=1 */
    l1[0x800] = L2_PT_BASE | 0x1u;                               /* L1 Coarse Page Table Descriptor */
    arm11_dmb();
}

static float compute_vfp_slice(uint32_t cid, uint32_t ncores) {
    float acc = 0.0f;
    for (uint32_t k = cid; k < 64u; k += ncores) {
        float a = (float)(k + 1u) * 0.5f;
        float b = (float)((k & 7u) + 1u) * 0.25f;
        acc += a * b; /* Emits hardware VFP VMUL.F32 / VADD.F32 / VMLA.F32! */
    }
    return acc;
}

void secondary_smp_main(uint32_t cid) {
    uint32_t cbar = read_cbar();
    enable_mmu_dcache_smp(L1_PT_BASE);

    /* Enable local LegDIC CPU interface + PPI #29 Private Timer */
    *(volatile uint32_t *)(cbar + 0x1100u) = (1u << 29) | 0xFFFFu;
    *(volatile uint32_t *)(cbar + 0x0104u) = 0xF0u;
    *(volatile uint32_t *)(cbar + 0x0100u) = 1u;
    __asm volatile ("cpsie i" ::: "memory");

    /* Fire single-shot Per-CPU Private Timer (PPI #29) */
    *(volatile uint32_t *)(cbar + 0x0600u) = 20u + (cid * 4u);
    *(volatile uint32_t *)(cbar + 0x0608u) = 0x5u; /* IRQ_EN=1, AUTO=0, EN=1 */

    atomic_add_u32(&g_online_mask, (1u << cid));

    /* Phase 1: Core 2 modifies cached VA 0x8000_0000 to trigger LegSCU L1 D$ snoop invalidation on Core 0! */
    while (g_phase < 1u) { }
    if (cid == 2u) {
        COHERENT_VA_ALIAS = 0x5C00C0DEu;
        arm11_dmb();
        g_coherent_ack = 1u;
    }

    /* Phase 2: 4-Core Coherent LDREX/STREX Torture + Parallel Hardware VFP Dot-Product */
    while (g_phase < 2u) { }
    for (uint32_t i = 0; i < 300u; i++) {
        atomic_add_u32(&g_atomic_counter, 1u);
    }
    g_vfp_partial[cid] = compute_vfp_slice(cid, 4u);
    arm11_dmb();
    atomic_add_u32(&g_done_mask, (1u << cid));
}

int cpu0_smp_main(void) {
    uint32_t midr = read_midr();
    uint32_t cbar = read_cbar();
    SYS_MBOX(1) = midr;
    SYS_MBOX(2) = cbar;
    if (midr != 0x4C0FB024u) { SYS_MBOX(0) = 0xFA110001u; return 1; }
    if (cbar != 0x1F000000u) { SYS_MBOX(0) = 0xFA110002u; return 1; }

    /* 1. Build 2-Level VMSAv6/v7 Page Tables & Enable MMU + L1 D-Cache + ACTLR.SMP on CPU0 */
    build_vmsa_page_tables();
    *(volatile uint32_t *)COHERENT_PA_PAGE = 0x11112222u;
    enable_mmu_dcache_smp(L1_PT_BASE);

    /* 2. Enable LegSCU (+0x0000) & LegDIC (+0x1000 / +0x0100), then wake CPU1..CPU3! */
    volatile uint32_t *scu_ctrl = (volatile uint32_t *)(cbar + 0x0000u);
    volatile uint32_t *scu_cfg  = (volatile uint32_t *)(cbar + 0x0004u);
    volatile uint32_t *scu_pwr  = (volatile uint32_t *)(cbar + 0x0008u);

    *scu_ctrl = 1u; /* Enable LegSCU Hardware L1 D-Cache Snoop Broadcaster! */
    *(volatile uint32_t *)(cbar + 0x1000u) = 1u; /* ICDDCR Enable */
    *(volatile uint32_t *)(cbar + 0x1100u) = (1u << 29) | 0xFFFFu;
    *(volatile uint32_t *)(cbar + 0x0104u) = 0xF0u;
    *(volatile uint32_t *)(cbar + 0x0100u) = 1u; /* ICCICR Enable */
    __asm volatile ("cpsie i" ::: "memory");

    /* Arm CPU0 Private Timer (PPI #29) */
    *(volatile uint32_t *)(cbar + 0x0600u) = 16u;
    *(volatile uint32_t *)(cbar + 0x0608u) = 0x5u;

    atomic_add_u32(&g_online_mask, 1u);
    *scu_pwr = 0xFu; /* Release CPU1, CPU2, CPU3 into SMP boot! */

    while (g_online_mask != 0xFu) { }
    uint32_t cfg_val = *scu_cfg; /* All 4 cores now have ACTLR.SMP=1 & SCTLR.C=1 => 0xF3! */
    SYS_MBOX(3) = cfg_val;
    if ((cfg_val & 0xFFu) != 0xF3u) { SYS_MBOX(0) = 0xFA110003u; return 1; }

    /* 3. Broadcast SGI #3 to All-Other-CPUs (filter=01) via LegDIC ICDSGIR (+0x1F00) */
    *(volatile uint32_t *)(cbar + 0x1F00u) = (1u << 24) | 3u;
    while (g_sgi5_replies_to_c0 != 3u) { }

    while (g_ptimer_ppi29_hits[0] == 0u || g_ptimer_ppi29_hits[1] == 0u ||
           g_ptimer_ppi29_hits[2] == 0u || g_ptimer_ppi29_hits[3] == 0u) { }
    SYS_MBOX(4) = (g_sgi5_replies_to_c0 << 16) |
                  (g_ptimer_ppi29_hits[0] + g_ptimer_ppi29_hits[1] + g_ptimer_ppi29_hits[2] + g_ptimer_ppi29_hits[3]);

    /* 4. Hardware LegSCU L1 D-Cache Coherency Test via 4KB Page VA 0x8000_0000:
          - CPU0 reads VA 0x8000_0000 twice (allocating & hitting 0x11112222 in CPU0's L1 D-Cache!)
          - CPU2 writes 0x5C00C0DE to VA 0x8000_0000
          - LegSCU snoops & invalidates CPU0's L1 D-Cache line -> CPU0 immediately reads 0x5C00C0DE! */
    uint32_t c_rd1 = COHERENT_VA_ALIAS;
    uint32_t c_rd2 = COHERENT_VA_ALIAS;
    if (c_rd1 != 0x11112222u || c_rd2 != 0x11112222u) { SYS_MBOX(0) = 0xFA110004u; return 1; }

    g_phase = 1u;
    arm11_dmb();
    while (!g_coherent_ack) { }
    uint32_t c_rd_after_snoop = COHERENT_VA_ALIAS;
    SYS_MBOX(5) = c_rd_after_snoop;
    if (c_rd_after_snoop != 0x5C00C0DEu) { SYS_MBOX(0) = 0xFA110005u; return 1; }

    /* 5. 4-Core Coherent LDREX/STREX Torture (1200 increments) + 4-Core Parallel VFP FP32 Dot-Product */
    g_phase = 2u;
    arm11_dmb();
    for (uint32_t i = 0; i < 300u; i++) {
        atomic_add_u32(&g_atomic_counter, 1u);
    }
    g_vfp_partial[0] = compute_vfp_slice(0u, 4u);
    atomic_add_u32(&g_done_mask, 1u);
    while (g_done_mask != 0xFu) { }

    SYS_MBOX(6) = g_atomic_counter;
    if (g_atomic_counter != 1200u) { SYS_MBOX(0) = 0xFA110006u; return 1; }

    float par_fp = g_vfp_partial[0] + g_vfp_partial[1] + g_vfp_partial[2] + g_vfp_partial[3];
    float ref_fp = compute_vfp_slice(0u, 1u);
    union { float f; uint32_t u; } up, ur;
    up.f = par_fp;
    ur.f = ref_fp;
    SYS_MBOX(7) = up.u;
    SYS_MBOX(8) = ur.u;
    if (up.u != ur.u) { SYS_MBOX(0) = 0xFA110007u; return 1; }

    SYS_MBOX(0) = 0x114CCAFEu; /* 4-Core Leg11-MPCore Coherent SMP PASS! */
    return 0;
}
