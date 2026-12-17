#include <stdint.h>

#define SYS_MBOX(k)         (*(volatile uint32_t *)(0x40000000u + ((k) * 4u)))
#define L1_PT_BASE          0x20000000u /* 16 KB L1 page table */
#define L2_PT_BASE          0x20004400u /* 1 KB L2 page table for VA 0x8000_0000 */
#define COHERENT_PA_PAGE    0x20004000u /* VA 0x8000_0000 -> Coherent Snoop Page */
#define COW_PA_PAGE         0x20005000u /* VA 0x8000_1000 -> Initially RO -> COW RW Page */
#define COHERENT_VA_ALIAS   (*(volatile uint32_t *)0x80000000u)
#define COW_VA_ALIAS        (*(volatile uint32_t *)0x80001000u)

extern uint32_t a7_dual_issue_kernel(uint32_t iters);
extern uint32_t thumb2_interwork_div_kernel(uint32_t a, uint32_t b);

static inline uint32_t read_midr(void)  { uint32_t v; __asm volatile("mrc p15,0,%0,c0,c0,0":"=r"(v)); return v; }
static inline uint32_t read_mpidr(void) { uint32_t v; __asm volatile("mrc p15,0,%0,c0,c0,5":"=r"(v)); return v; }
static inline uint32_t read_cbar(void)  { uint32_t v; __asm volatile("mrc p15,4,%0,c15,c0,0":"=r"(v)); return v; }

static inline void enable_v7_mmu_smp(uint32_t ttbr0) {
    uint32_t sctlr;
    __asm volatile("mcr p15,0,%0,c2,c0,0"::"r"(ttbr0):"memory");
    __asm volatile("mcr p15,0,%0,c2,c0,2"::"r"(0u):"memory");          /* TTBCR.N = 0 */
    __asm volatile("mcr p15,0,%0,c3,c0,0"::"r"(0x55555555u):"memory"); /* Client domains */
    __asm volatile("mcr p15,0,%0,c13,c0,1"::"r"(0x00000001u):"memory");/* ASID = 1 */
    __asm volatile("mcr p15,0,%0,c8,c7,0"::"r"(0u):"memory");          /* TLBIALL */
    __asm volatile("mcr p15,0,%0,c1,c0,1"::"r"(0x41u):"memory");       /* ACTLR.SMP=1 */
    __asm volatile("mrc p15,0,%0,c1,c0,0":"=r"(sctlr));
    sctlr |= (1u << 0) | (1u << 2) | (1u << 12);                       /* M=1, C=1, I=1 */
    __asm volatile("mcr p15,0,%0,c1,c0,0"::"r"(sctlr):"memory");
    __asm volatile("isb":::"memory");
}

static inline void atomic_add_u32(volatile uint32_t *ptr, uint32_t val) {
    uint32_t tmp, st;
    do {
        __asm volatile("ldrex %0,[%2]\nadd %0,%0,%3\nstrex %1,%0,[%2]"
            :"=&r"(tmp),"=&r"(st):"r"(ptr),"r"(val):"cc","memory");
    } while (st != 0u);
}

static volatile uint32_t g_online_mask = 0;
static volatile uint32_t g_sgi_ping_c1 = 0;
static volatile uint32_t g_sgi_pong_c0 = 0;
static volatile uint32_t g_ppi29_hits[2];
static volatile uint32_t g_svc_hits = 0;
static volatile uint32_t g_cow_faults = 0;
static volatile uint32_t g_phase = 0;
static volatile uint32_t g_snoop_ack = 0;
static volatile uint32_t g_excl_counter = 0;
static volatile uint32_t g_dual_chk[2];
static volatile float    g_vfp_part[2];
static volatile uint32_t g_done_mask = 0;

uint32_t max0_perf_svc_handler(uint32_t arg) {
    g_svc_hits++;
    return arg + 0xA700u;
}

void max0_perf_dabt_cow_handler(void) {
    uint32_t dfar;
    __asm volatile("mrc p15,0,%0,c6,c0,0":"=r"(dfar));
    if ((dfar & ~0xFFFu) == 0x80001000u) {
        volatile uint32_t *l2 = (volatile uint32_t *)L2_PT_BASE;
        /* Upgrade L2 PTE for VA 0x8000_1000 from Read-Only (AP=111) to Full RW (AP=011)! */
        l2[1] = COW_PA_PAGE | (3u << 4) | (1u << 3) | 0x2u;
        __asm volatile("dsb":::"memory");
        __asm volatile("mcr p15,0,%0,c8,c7,1"::"r"(0x80001000u):"memory"); /* TLBIMVA */
        __asm volatile("isb":::"memory");
        g_cow_faults++;
    }
}

void max0_perf_irq_dispatch(void) {
    uint32_t cbar = read_cbar();
    uint32_t cid  = read_mpidr() & 3u;
    uint32_t iar  = *(volatile uint32_t *)(cbar + 0x010Cu);
    uint32_t id   = iar & 0x3FFu;
    if (id == 3u && cid == 1u) {
        g_sgi_ping_c1++;
        *(volatile uint32_t *)(cbar + 0x1F00u) = (0u << 24) | (1u << 16) | 5u; /* Pong SGI#5 -> CPU0 */
    } else if (id == 5u && cid == 0u) {
        g_sgi_pong_c0++;
    } else if (id == 29u) {
        *(volatile uint32_t *)(cbar + 0x060Cu) = 1u;
        g_ppi29_hits[cid]++;
    }
    *(volatile uint32_t *)(cbar + 0x0110u) = iar;
}

static void build_v7_page_tables(void) {
    volatile uint32_t *l1 = (volatile uint32_t *)L1_PT_BASE;
    volatile uint32_t *l2 = (volatile uint32_t *)L2_PT_BASE;
    for (uint32_t i = 0; i < 1024u; i++) l1[i] = 0u;
    l1[0x000] = 0x00000000u | (3u << 10) | 0x2u;
    l1[0x1F0] = 0x1F000000u | (3u << 10) | 0x2u;
    l1[0x200] = 0x20000000u | (3u << 10) | (1u << 3) | 0x2u;
    l1[0x400] = 0x40000000u | (3u << 10) | 0x2u;

    for (uint32_t j = 0; j < 256u; j++) l2[j] = 0u;
    l2[0]     = COHERENT_PA_PAGE | (3u << 4) | (1u << 3) | 0x2u;         /* RW Cacheable */
    l2[1]     = COW_PA_PAGE | (1u << 9) | (3u << 4) | (1u << 3) | 0x2u;  /* RO (AP2=1, AP=11) -> triggers COW! */
    l1[0x800] = L2_PT_BASE | 0x1u;
    __asm volatile("dsb":::"memory");
}

static float compute_vfp_slice(uint32_t cid, uint32_t ncores) {
    float acc = 0.0f;
    for (uint32_t k = cid; k < 64u; k += ncores) {
        acc += ((float)(k + 1u) * 0.5f) * ((float)((k & 7u) + 1u) * 0.25f);
    }
    return acc;
}

void cpu1_dual_main(uint32_t cid) {
    uint32_t cbar = read_cbar();
    enable_v7_mmu_smp(L1_PT_BASE);
    *(volatile uint32_t *)(cbar + 0x1100u) = (1u << 29) | 0xFFFFu;
    *(volatile uint32_t *)(cbar + 0x0104u) = 0xF0u;
    *(volatile uint32_t *)(cbar + 0x0100u) = 1u;
    __asm volatile("cpsie i":::"memory");

    *(volatile uint32_t *)(cbar + 0x0600u) = 24u;
    *(volatile uint32_t *)(cbar + 0x0608u) = 0x5u;
    atomic_add_u32(&g_online_mask, (1u << cid));

    while (g_phase < 1u) { }
    COHERENT_VA_ALIAS = 0xA7C0DE01u; /* Triggers LegSCU snoop invalidation on CPU0! */
    __asm volatile("dmb":::"memory");
    g_snoop_ack = 1u;

    while (g_phase < 2u) { }
    /* Parallel High-ILP Partial Dual-Issue Kernel + LDREX/STREX + VFPv3-D16! */
    g_dual_chk[1] = a7_dual_issue_kernel(128u);
    for (uint32_t i = 0; i < 300u; i++) atomic_add_u32(&g_excl_counter, 1u);
    g_vfp_part[1] = compute_vfp_slice(1u, 2u);
    __asm volatile("dmb":::"memory");
    atomic_add_u32(&g_done_mask, 2u);
}

int cpu0_dual_main(void) {
    uint32_t midr = read_midr(), cbar = read_cbar();
    SYS_MBOX(1) = midr;
    SYS_MBOX(2) = cbar;
    if (midr != 0x4C0FC075u || cbar != 0x1F000000u) { SYS_MBOX(0) = 0xFA110001u; return 1; }

    build_v7_page_tables();
    *(volatile uint32_t *)COHERENT_PA_PAGE = 0x11223344u;
    *(volatile uint32_t *)COW_PA_PAGE      = 0x55667788u;
    enable_v7_mmu_smp(L1_PT_BASE);

    /* Test Thumb-2 Interworking + Hardware SDIV/UDIV */
    uint32_t div_res = thumb2_interwork_div_kernel(1000u, 7u);
    SYS_MBOX(3) = div_res; /* 142 + 142 = 284 */
    if (div_res != 284u) { SYS_MBOX(0) = 0xFA110002u; return 1; }

    /* Test SVC Syscall + 4KB Read-Only Page Fault COW + TLBIMVA */
    uint32_t svc_ret = 0x22u;
    __asm volatile("mov r0, %0\nsvc #0\nmov %0, r0" : "+r"(svc_ret) :: "r0", "memory");
    if (svc_ret != 0xA722u || g_svc_hits != 1u) { SYS_MBOX(0) = 0xFA110003u; return 1; }

    COW_VA_ALIAS = 0xC0FFEE77u; /* Traps to DABT -> upgrades PTE to RW + TLBIMVA -> retries cleanly! */
    if (g_cow_faults != 1u || COW_VA_ALIAS != 0xC0FFEE77u) { SYS_MBOX(0) = 0xFA110004u; return 1; }
    SYS_MBOX(4) = (g_svc_hits << 16) | g_cow_faults;

    /* Enable LegSCU + LegDIC & Wake CPU1 */
    *(volatile uint32_t *)(cbar + 0x0000u) = 1u;
    *(volatile uint32_t *)(cbar + 0x1000u) = 1u;
    *(volatile uint32_t *)(cbar + 0x1100u) = (1u << 29) | 0xFFFFu;
    *(volatile uint32_t *)(cbar + 0x0104u) = 0xF0u;
    *(volatile uint32_t *)(cbar + 0x0100u) = 1u;
    __asm volatile("cpsie i":::"memory");

    *(volatile uint32_t *)(cbar + 0x0600u) = 16u;
    *(volatile uint32_t *)(cbar + 0x0608u) = 0x5u;

    atomic_add_u32(&g_online_mask, 1u);
    *(volatile uint32_t *)(cbar + 0x0008u) = 0x3u; /* Wake CPU1! */
    while (g_online_mask != 0x3u) { }
    SYS_MBOX(5) = *(volatile uint32_t *)(cbar + 0x0004u); /* SCU_CFG = 0x31 */

    /* SGI Ping-Pong CPU0 -> CPU1 -> CPU0 + Private Timer PPI #29 */
    *(volatile uint32_t *)(cbar + 0x1F00u) = (0u << 24) | (2u << 16) | 3u;
    while (g_sgi_pong_c0 == 0u || g_ppi29_hits[0] == 0u || g_ppi29_hits[1] == 0u) { }
    SYS_MBOX(6) = (g_sgi_pong_c0 << 16) | (g_ppi29_hits[0] + g_ppi29_hits[1]);

    /* Hardware LegSCU L1 D-Cache Coherency Test */
    if (COHERENT_VA_ALIAS != 0x11223344u || COHERENT_VA_ALIAS != 0x11223344u) { SYS_MBOX(0) = 0xFA110005u; return 1; }
    g_phase = 1u;
    __asm volatile("dmb":::"memory");
    while (!g_snoop_ack) { }
    uint32_t post_sn = COHERENT_VA_ALIAS;
    SYS_MBOX(7) = post_sn;
    if (post_sn != 0xA7C0DE01u) { SYS_MBOX(0) = 0xFA110006u; return 1; }

    /* Dual-Core Parallel Partial Dual-Issue Kernel + LDREX/STREX + VFPv3-D16 */
    g_phase = 2u;
    __asm volatile("dmb":::"memory");
    g_dual_chk[0] = a7_dual_issue_kernel(128u);
    for (uint32_t i = 0; i < 300u; i++) atomic_add_u32(&g_excl_counter, 1u);
    g_vfp_part[0] = compute_vfp_slice(0u, 2u);
    atomic_add_u32(&g_done_mask, 1u);
    while (g_done_mask != 0x3u) { }

    SYS_MBOX(8) = g_excl_counter;
    SYS_MBOX(9) = g_dual_chk[0];
    if (g_excl_counter != 600u || g_dual_chk[0] != g_dual_chk[1]) { SYS_MBOX(0) = 0xFA110007u; return 1; }

    union { float f; uint32_t u; } up, ur;
    up.f = g_vfp_part[0] + g_vfp_part[1];
    ur.f = compute_vfp_slice(0u, 1u);
    SYS_MBOX(10) = up.u;
    if (up.u != ur.u) { SYS_MBOX(0) = 0xFA110008u; return 1; }

    SYS_MBOX(0) = 0xA702CAFEu; /* Dual-Core Radix-Max0Performance PASS! */
    return 0;
}
