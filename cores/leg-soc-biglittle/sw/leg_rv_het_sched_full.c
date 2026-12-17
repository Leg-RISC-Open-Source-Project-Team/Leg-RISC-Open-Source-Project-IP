#include <stdint.h>

#define PERIPHBASE     0x1F000000u
#define SCU_CTRL       (*(volatile uint32_t *)(PERIPHBASE + 0x0000u))
#define SCU_BOOT_REL   (*(volatile uint32_t *)(PERIPHBASE + 0x0008u))
#define SCU_SNOOP_CNT  (*(volatile uint32_t *)(PERIPHBASE + 0x0010u))
#define DIC_CPU_ICR    (*(volatile uint32_t *)(PERIPHBASE + 0x0100u))
#define DIC_CPU_PMR    (*(volatile uint32_t *)(PERIPHBASE + 0x0104u))
#define DIC_CPU_IAR    (*(volatile uint32_t *)(PERIPHBASE + 0x010Cu))
#define DIC_CPU_EOIR   (*(volatile uint32_t *)(PERIPHBASE + 0x0110u))
#define GTIMER_LO      (*(volatile uint32_t *)(PERIPHBASE + 0x0200u))
#define PTIMER_LOAD    (*(volatile uint32_t *)(PERIPHBASE + 0x0600u))
#define PTIMER_CTRL    (*(volatile uint32_t *)(PERIPHBASE + 0x0608u))
#define PTIMER_ISR     (*(volatile uint32_t *)(PERIPHBASE + 0x060Cu))
#define DIC_DIST_DCR   (*(volatile uint32_t *)(PERIPHBASE + 0x1000u))
#define DIC_DIST_ISER0 (*(volatile uint32_t *)(PERIPHBASE + 0x1100u))
#define DIC_DIST_SGIR  (*(volatile uint32_t *)(PERIPHBASE + 0x1F00u))
#define SYS_MBOX(k)    (*(volatile uint32_t *)(0x40000000u + ((k) * 4u)))

#define L1_PT_BASE     0x20000000u
#define L2_PT_BASE     0x20004400u
#define COW_PA_RO      0x20005000u
#define COW_PA_RW      0x20006000u
#define COW_VA_ADDR    0x80000000u

/* 2 Big (1024) + 2 Little (600) capacity table */
static const uint32_t g_cap[4] = { 1024u, 1024u, 600u, 600u };

static volatile uint32_t g_online[4]   = {1u, 0u, 0u, 0u};
static volatile uint32_t g_sgi_rx[4]   = {0u, 0u, 0u, 0u};
static volatile uint32_t g_ppi29_rx[4] = {0u, 0u, 0u, 0u};
static volatile uint32_t g_cow_faults  = 0u;
static volatile uint32_t g_phase       = 0u;

/* Experiment 1: Live Integer + VFPv3-D16 Hot-Migration (Big CPU0 <-> Little CPU2) */
static volatile uint32_t g_hot_owner   = 0u;
static volatile uint32_t g_hot_steps   = 0u;
static volatile uint32_t g_hot_int_acc = 0u;
static volatile float    g_hot_fp_acc  = 0.0f;
static volatile uint32_t g_cyc_big     = 0u;
static volatile uint32_t g_cyc_little  = 0u;

/* Experiment 2: 4-Core Capacity-Aware Auto-Placed Tasks */
static volatile uint32_t g_task_cpu[4];
static volatile uint32_t g_task_done[4] = {0u, 0u, 0u, 0u};
static volatile uint32_t g_cpu_load[4]  = {0u, 0u, 0u, 0u};

/* Experiment 4: 4-Core Cross-Cluster Atomic Counter (4 x 200 = 800) */
static volatile uint32_t g_atomic_cnt   = 0u;
static volatile uint32_t g_atomic_done[4] = {0u, 0u, 0u, 0u};

static inline uint32_t read_cpuid(void) {
    uint32_t v; __asm volatile("mrc p15,0,%0,c0,c0,5":"=r"(v)); return v & 3u;
}
static inline void send_sgi(uint32_t tgt, uint32_t id) {
    DIC_DIST_SGIR = (0u << 24) | ((1u << tgt) << 16) | (id & 0xFu);
}

/* RV-style capacity-aware CPU selector with load balancing */
static uint32_t rv_select_cpu(uint32_t util) {
    uint32_t best = 0u, best_cap = 0xFFFFFFFFu, best_load = 0xFFFFFFFFu;
    for (uint32_t c = 0u; c < 4u; c++) {
        if (g_cap[c] >= util) {
            if (g_cap[c] < best_cap || (g_cap[c] == best_cap && g_cpu_load[c] < best_load)) {
                best = c; best_cap = g_cap[c]; best_load = g_cpu_load[c];
            }
        }
    }
    g_cpu_load[best] += util;
    return best;
}

__attribute__((noinline))
static uint32_t int_chunk(uint32_t seed, uint32_t iters) {
    uint32_t a = seed ^ 0x13579BDFu, b = seed + 0x2468ACE0u;
    uint32_t c = seed ^ 0x55AA55AAu, d = seed + 0x9E3779B1u;
    for (uint32_t i = 0u; i < iters; i++) {
        a = a + 3u;  b = b ^ 5u;
        c = c + 7u;  d = d ^ 11u;
        a = a ^ b;   c = c + d;
        b = b + 13u; d = d ^ 17u;
        a = a + c;   b = b ^ d;
    }
    return a ^ b ^ c ^ d;
}

__attribute__((noinline))
static float vfp_chunk(float acc, uint32_t step) {
    float x = (float)(step + 1u) * 0.5f;
    for (uint32_t k = 0u; k < 16u; k++) {
        acc += x * ((float)((k & 3u) + 1u) * 0.25f);
    }
    return acc;
}

static void enable_mmu_dic_timer(void) {
    uint32_t sctlr;
    __asm volatile("mcr p15,0,%0,c2,c0,0"::"r"(L1_PT_BASE):"memory");
    __asm volatile("mcr p15,0,%0,c3,c0,0"::"r"(0x55555555u):"memory");
    __asm volatile("mcr p15,0,%0,c1,c0,1"::"r"(0x41u):"memory");
    __asm volatile("mrc p15,0,%0,c1,c0,0":"=r"(sctlr));
    sctlr |= (1u << 0) | (1u << 2) | (1u << 12);
    __asm volatile("mcr p15,0,%0,c1,c0,0"::"r"(sctlr):"memory");
    __asm volatile("isb":::"memory");

    DIC_DIST_ISER0 = (1u << 29) | 0xFFFFu;
    DIC_CPU_PMR    = 0xF0u;
    DIC_CPU_ICR    = 1u;
    PTIMER_LOAD    = 256u;
    PTIMER_CTRL    = 0x7u; /* Enable + Auto-Reload + IRQ */
    __asm volatile("cpsie i":::"memory");
}

void cow_data_abort_handler(void) {
    uint32_t dfar;
    __asm volatile("mrc p15,0,%0,c6,c0,0":"=r"(dfar));
    if ((dfar & 0xFFFFF000u) == COW_VA_ADDR) {
        /* Copy RO page to private RW page, remap L2[0] as RW, and TLBIMVA! */
        *(volatile uint32_t *)COW_PA_RW = *(volatile uint32_t *)COW_PA_RO;
        volatile uint32_t *l2 = (volatile uint32_t *)L2_PT_BASE;
        l2[0] = COW_PA_RW | (3u << 4) | (1u << 3) | 0x2u; /* AP=RW, Cacheable */
        __asm volatile("dsb\nmcr p15,0,%0,c8,c7,1\ndsb\nisb"::"r"(COW_VA_ADDR):"memory");
        g_cow_faults++;
    }
}

void het4_irq_handler(void) {
    uint32_t c   = read_cpuid();
    uint32_t iar = DIC_CPU_IAR;
    uint32_t id  = iar & 0x3FFu;
    if (id < 16u)       g_sgi_rx[c]++;
    else if (id == 29u) { PTIMER_ISR = 1u; g_ppi29_rx[c]++; }
    DIC_CPU_EOIR = iar;
}

static void atomic_stress(uint32_t n) {
    for (uint32_t i = 0u; i < n; i++) {
        uint32_t v, st;
        do {
            __asm volatile("ldrex %0,[%2]\nadd %0,%0,#1\nstrex %1,%0,[%2]":"=&r"(v),"=&r"(st):"r"(&g_atomic_cnt):"cc","memory");
        } while (st != 0u);
    }
}

void worker_core_main(uint32_t cid) {
    enable_mmu_dic_timer();
    g_online[cid] = 1u;

    /* Exp 1: Little Core 2 partners with Big Core 0 for live Int+VFP hot-migration */
    while (g_phase < 2u) {
        if (cid == 2u && g_phase == 1u && g_hot_owner == 2u && g_hot_steps < 6u) {
            uint32_t t0 = GTIMER_LO;
            g_hot_int_acc = int_chunk(g_hot_int_acc, 32u);
            g_hot_fp_acc  = vfp_chunk(g_hot_fp_acc, g_hot_steps);
            g_cyc_little += (GTIMER_LO - t0);
            g_hot_steps++;
            g_hot_owner = 0u;
            __asm volatile("dsb":::"memory");
            send_sgi(0u, 0u);
        }
    }

    /* Exp 2: Execute auto-placed task assigned to this core */
    for (uint32_t t = 0u; t < 4u; t++) {
        if (g_task_cpu[t] == cid) {
            volatile uint32_t r = int_chunk(0x1000u + t, 16u);
            (void)r;
            g_task_done[t] = 1u;
        }
    }
    while (g_phase < 3u) { }

    /* Exp 4: 4-Core Cross-Cluster LDREX/STREX (200 each -> 800 total) */
    atomic_stress(200u);
    g_atomic_done[cid] = 1u;
}

int big0_full_main(void) {
    volatile uint32_t *l1 = (volatile uint32_t *)L1_PT_BASE;
    volatile uint32_t *l2 = (volatile uint32_t *)L2_PT_BASE;
    for (uint32_t i = 0u; i < 1024u; i++) l1[i] = 0u;
    l1[0x000] = 0x00000000u | (3u << 10) | 0x2u;
    l1[0x1F0] = 0x1F000000u | (3u << 10) | 0x2u;
    l1[0x200] = 0x20000000u | (3u << 10) | (1u << 3) | 0x2u;
    l1[0x400] = 0x40000000u | (3u << 10) | 0x2u;

    /* 4KB Read-Only COW page at VA 0x8000_0000 -> PA 0x2000_5000 (AP[2]=1, AP[1:0]=01 -> RO!) */
    *(volatile uint32_t *)COW_PA_RO = 0xC0001111u;
    for (uint32_t j = 0u; j < 256u; j++) l2[j] = 0u;
    l2[0]     = COW_PA_RO | (1u << 9) | (1u << 4) | (1u << 3) | 0x2u;
    l1[0x800] = L2_PT_BASE | 0x1u;

    SCU_CTRL     = 1u;
    DIC_DIST_DCR = 1u;
    enable_mmu_dic_timer();

    /* Boot Big1 + Little2 + Little3 via transparent LegSCU */
    SCU_BOOT_REL = 0xFu;
    while (!(g_online[1] && g_online[2] && g_online[3])) { }

    /* =========================================================================
     * Exp 1: Live Int + VFPv3-D16 Hot-Migration (Big CPU0 <-> Little CPU2)
     * ========================================================================= */
    uint32_t ref_i = 0xCAFE0001u;
    float    ref_f = 0.0f;
    for (uint32_t k = 0u; k < 6u; k++) {
        ref_i = int_chunk(ref_i, 32u);
        ref_f = vfp_chunk(ref_f, k);
    }

    g_hot_int_acc = 0xCAFE0001u;
    g_hot_fp_acc  = 0.0f;
    g_hot_steps   = 0u;
    g_hot_owner   = 0u;
    g_phase       = 1u;

    while (g_hot_steps < 6u) {
        if (g_hot_owner == 0u && g_hot_steps < 6u) {
            uint32_t t0 = GTIMER_LO;
            g_hot_int_acc = int_chunk(g_hot_int_acc, 32u);
            g_hot_fp_acc  = vfp_chunk(g_hot_fp_acc, g_hot_steps);
            g_cyc_big    += (GTIMER_LO - t0);
            g_hot_steps++;
            if (g_hot_steps < 6u) {
                g_hot_owner = 2u;
                __asm volatile("dsb":::"memory");
                send_sgi(2u, 0u);
            }
        }
    }

    union { float f; uint32_t u; } u_got, u_ref;
    u_got.f = g_hot_fp_acc; u_ref.f = ref_f;
    uint32_t exp1_ok = (g_hot_int_acc == ref_i && u_got.u == u_ref.u && g_cyc_big < g_cyc_little) ? 1u : 0u;
    SYS_MBOX(1) = g_cyc_big;
    SYS_MBOX(2) = g_cyc_little;
    SYS_MBOX(3) = u_got.u;
    SYS_MBOX(10) = g_hot_int_acc;
    SYS_MBOX(11) = ref_i;
    SYS_MBOX(12) = u_ref.u;

    /* =========================================================================
     * Exp 2: 4-Core RV-Style Capacity-Aware Auto-Scheduling (2 Heavy -> Big0/1, 2 Light -> Little2/3)
     * ========================================================================= */
    g_task_cpu[0] = rv_select_cpu(920u); /* Expect Big 0 */
    g_task_cpu[1] = rv_select_cpu(880u); /* Expect Big 1 */
    g_task_cpu[2] = rv_select_cpu(250u); /* Expect Little 2 */
    g_task_cpu[3] = rv_select_cpu(180u); /* Expect Little 3 */
    g_phase = 2u;
    if (g_task_cpu[0] == 0u) { volatile uint32_t r = int_chunk(0x1000u, 16u); (void)r; g_task_done[0] = 1u; }
    while (!(g_task_done[0] && g_task_done[1] && g_task_done[2] && g_task_done[3])) { }
    uint32_t exp2_ok = (g_task_cpu[0] < 2u && g_task_cpu[1] < 2u && g_task_cpu[2] >= 2u && g_task_cpu[3] >= 2u) ? 1u : 0u;
    SYS_MBOX(4) = (g_task_cpu[0] << 24) | (g_task_cpu[1] << 16) | (g_task_cpu[2] << 8) | g_task_cpu[3];

    /* =========================================================================
     * Exp 3: 2-Level VMSAv7 MMU 4KB Write-Protect COW Data Abort + TLBIMVA
     * ========================================================================= */
    uint32_t pre_cow = *(volatile uint32_t *)COW_VA_ADDR;
    *(volatile uint32_t *)COW_VA_ADDR = 0xC000CAFEu; /* Triggers COW Data Abort -> remaps RW -> re-executes! */
    uint32_t post_cow = *(volatile uint32_t *)COW_VA_ADDR;
    uint32_t exp3_ok = (pre_cow == 0xC0001111u && post_cow == 0xC000CAFEu && g_cow_faults == 1u) ? 1u : 0u;
    SYS_MBOX(5) = (g_cow_faults << 16) | (post_cow & 0xFFFFu);

    /* =========================================================================
     * Exp 4: 4-Core Cross-Cluster LDREX/STREX (800/800) + LegSCU Write-Snoop Stress
     * ========================================================================= */
    g_phase = 3u;
    atomic_stress(200u);
    g_atomic_done[0] = 1u;
    while (!(g_atomic_done[1] && g_atomic_done[2] && g_atomic_done[3])) { }

    SYS_MBOX(6) = g_atomic_cnt;
    SYS_MBOX(7) = SCU_SNOOP_CNT;
    SYS_MBOX(8) = g_ppi29_rx[0] + g_ppi29_rx[1] + g_ppi29_rx[2] + g_ppi29_rx[3];
    SYS_MBOX(9) = (exp1_ok << 8) | (exp2_ok << 4) | exp3_ok;

    if (exp1_ok && exp2_ok && exp3_ok && g_atomic_cnt == 800u && SCU_SNOOP_CNT > 0u) {
        SYS_MBOX(0) = 0xB164C0DEu; /* 2Big+2Little FULL PASS! */
        return 0;
    } else {
        SYS_MBOX(0) = 0xFA110000u | SYS_MBOX(9);
        return 1;
    }
}
