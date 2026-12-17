#include <stdint.h>
#define SYS_MBOX(k)       (*(volatile uint32_t *)(0x40000000u + ((k) * 4u)))
#define L1_PT_BASE        0x20000000u
#define L2_PT_BASE        0x20004400u
#define TEST_PA_PAGE      0x20005000u
#define TEST_VA_ALIAS     (*(volatile uint32_t *)0x80000000u)

static volatile uint32_t g_sgi_self = 0, g_ppi29 = 0;

static inline uint32_t read_midr(void) { uint32_t v; __asm volatile("mrc p15,0,%0,c0,c0,0":"=r"(v)); return v; }
static inline uint32_t read_cbar(void) { uint32_t v; __asm volatile("mrc p15,4,%0,c15,c0,0":"=r"(v)); return v; }

__attribute__((target("thumb"), noinline))
static uint32_t thumb2_div_and_dual_kernel(uint32_t n) {
    int32_t s = -1000;
    int32_t d = 7;
    int32_t q = s / d;              /* SDIV = -142 */
    uint32_t uq = 1000u / 7u;       /* UDIV = +142 */
    uint32_t a = 1u, b = 2u, c = 3u, e = 4u;
    for (uint32_t i = 0; i < n; i++) {
        a = a + 3u;  b = b + 5u;
        c = c ^ a;   e = e + b;
        a = a + 7u;  b = b ^ 11u;
        c = c + 13u; e = e ^ 17u;
    }
    return (uint32_t)(uq - (uint32_t)(-q)) + (a ^ b ^ c ^ e);
}

void max0_perf_irq_dispatch(void) {
    uint32_t cbar = read_cbar();
    uint32_t iar  = *(volatile uint32_t *)(cbar + 0x010Cu);
    uint32_t id   = iar & 0x3FFu;
    if (id == 7u)  g_sgi_self++;
    if (id == 29u) { *(volatile uint32_t *)(cbar + 0x060Cu) = 1u; g_ppi29++; }
    *(volatile uint32_t *)(cbar + 0x0110u) = iar;
}

int cpu0_perf_main(void) {
    uint32_t midr = read_midr(), cbar = read_cbar();
    SYS_MBOX(1) = midr;
    SYS_MBOX(2) = cbar;
    if (midr != 0x4C0FC075u || cbar != 0x1F000000u) { SYS_MBOX(0) = 0xFA110001u; return 1; }

    /* 1. Thumb-2 SDIV/UDIV + Partial Dual-Issue ALU burst */
    uint32_t t2_res = thumb2_div_and_dual_kernel(64u);
    SYS_MBOX(7) = t2_res;

    /* 2. 2-Level VMSAv7 MMU + L1 D$ hit */
    volatile uint32_t *l1 = (volatile uint32_t *)L1_PT_BASE;
    volatile uint32_t *l2 = (volatile uint32_t *)L2_PT_BASE;
    for (uint32_t i = 0; i < 1024u; i++) l1[i] = 0u;
    l1[0x000] = 0x00000000u | (3u << 10) | 0x2u;
    l1[0x1F0] = 0x1F000000u | (3u << 10) | 0x2u;
    l1[0x200] = 0x20000000u | (3u << 10) | (1u << 3) | 0x2u;
    l1[0x400] = 0x40000000u | (3u << 10) | 0x2u;
    for (uint32_t j = 0; j < 256u; j++) l2[j] = 0u;
    *(volatile uint32_t *)TEST_PA_PAGE = 0x5C00C0DEu;
    l2[0]     = TEST_PA_PAGE | (3u << 4) | (1u << 3) | 0x2u;
    l1[0x800] = L2_PT_BASE | 0x1u;

    uint32_t sctlr;
    __asm volatile("mcr p15,0,%0,c2,c0,0"::"r"(L1_PT_BASE):"memory");
    __asm volatile("mcr p15,0,%0,c3,c0,0"::"r"(0x55555555u):"memory");
    __asm volatile("mcr p15,0,%0,c1,c0,1"::"r"(0x41u):"memory");
    __asm volatile("mrc p15,0,%0,c1,c0,0":"=r"(sctlr));
    sctlr |= (1u << 0) | (1u << 2) | (1u << 12);
    __asm volatile("mcr p15,0,%0,c1,c0,0"::"r"(sctlr):"memory");
    __asm volatile("isb":::"memory");

    uint32_t v0 = TEST_VA_ALIAS, v1 = TEST_VA_ALIAS;
    SYS_MBOX(3) = v1;
    if (v0 != 0x5C00C0DEu || v1 != 0x5C00C0DEu) { SYS_MBOX(0) = 0xFA110002u; return 1; }

    /* 3. LegSCU + LegDIC Self-SGI #7 + Private Timer PPI #29 */
    *(volatile uint32_t *)(cbar + 0x0000u) = 1u;
    *(volatile uint32_t *)(cbar + 0x1000u) = 1u;
    *(volatile uint32_t *)(cbar + 0x1100u) = (1u << 29) | 0xFFFFu;
    *(volatile uint32_t *)(cbar + 0x0104u) = 0xF0u;
    *(volatile uint32_t *)(cbar + 0x0100u) = 1u;
    __asm volatile("cpsie i":::"memory");

    *(volatile uint32_t *)(cbar + 0x1F00u) = (2u << 24) | 7u;
    *(volatile uint32_t *)(cbar + 0x0600u) = 16u;
    *(volatile uint32_t *)(cbar + 0x0608u) = 0x5u;
    while (g_sgi_self == 0u || g_ppi29 == 0u) { }
    SYS_MBOX(4) = (g_sgi_self << 16) | g_ppi29;

    /* 4. LDREX / STREX Atomic Counter */
    volatile uint32_t lock_cnt = 0;
    for (uint32_t i = 0; i < 100u; i++) {
        uint32_t t, st;
        do {
            __asm volatile("ldrex %0,[%2]\nadd %0,%0,#1\nstrex %1,%0,[%2]":"=&r"(t),"=&r"(st):"r"(&lock_cnt):"cc","memory");
        } while (st != 0u);
    }
    SYS_MBOX(5) = lock_cnt;
    if (lock_cnt != 100u) { SYS_MBOX(0) = 0xFA110003u; return 1; }

    /* 5. Hardware VFPv3-D16 FP32 Dot-Product */
    float acc = 0.0f;
    for (uint32_t k = 0; k < 64u; k++) {
        acc += ((float)(k + 1u) * 0.5f) * ((float)((k & 7u) + 1u) * 0.25f);
    }
    union { float f; uint32_t u; } u; u.f = acc;
    SYS_MBOX(6) = u.u;
    if (u.u != 0x44978000u) { SYS_MBOX(0) = 0xFA110004u; return 1; }

    SYS_MBOX(0) = 0xA702CAFEu;
    return 0;
}
