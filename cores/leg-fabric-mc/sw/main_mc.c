#include <stdint.h>

/* LegFabric-MC Hardware Coordination Registers (0x5000_0000) */
#define FAB_CORE_ID          (*(volatile const uint32_t *)0x50000000u)
#define FAB_NUM_CORES        (*(volatile const uint32_t *)0x50000004u)
#define FAB_BOOT_ENABLE      (*(volatile uint32_t *)0x50000008u)
#define FAB_BOOT_ARG         (*(volatile uint32_t *)0x50000014u)
#define FAB_CYCLE_LO         (*(volatile const uint32_t *)0x50000030u)
#define FAB_SPINLOCK(k)      (*(volatile uint32_t *)(0x50000100u + ((k) * 4u)))
#define FAB_IPI_SEND         (*(volatile uint32_t *)0x50000200u)
#define FAB_IPI_CLEAR        (*(volatile uint32_t *)0x50000204u)
#define FAB_IPC_MBOX(c, w)   (*(volatile uint32_t *)(0x50000300u + ((c) * 16u) + ((w) * 4u)))

/* LegVIC Registers (0xE000_E000) */
#define NVIC_ISER0           (*(volatile uint32_t *)0xE000E100u)

/* Shared System Result Mailbox (0x4000_0000) */
#define SYS_MBOX(k)          (*(volatile uint32_t *)(0x40000000u + ((k) * 4u)))

#define SPIN_ITERS_PER_CORE  400u
#define EXCL_ITERS_PER_CORE  400u
#define EXCL_STEP            3u
#define VEC_LEN              512u

static volatile uint32_t g_core_online_mask = 0;
static volatile uint32_t g_ipi_handled[8];
static volatile uint32_t g_phase_go = 0;
static volatile uint32_t g_phase_done_mask = 0;

static volatile uint32_t g_spin_counter = 0;
static volatile uint32_t g_excl_counter = 0;
static volatile uint32_t g_excl_retries[8];
static volatile uint32_t g_partial_sum[8];

/* Hardware Spinlock acquire / release */
static inline void hw_spin_lock(uint32_t lock_id) {
    while (FAB_SPINLOCK(lock_id) == 0u) { }
    __asm volatile ("dmb" ::: "memory");
}

static inline void hw_spin_unlock(uint32_t lock_id) {
    __asm volatile ("dmb" ::: "memory");
    FAB_SPINLOCK(lock_id) = 1u;
}

/* Global Exclusive Monitor LDREX / STREX atomic add */
static inline uint32_t atomic_add_ldrex(volatile uint32_t *ptr, uint32_t delta) {
    uint32_t retries = 0, old_v, status;
    do {
        __asm volatile (
            "ldrex %0, [%2]\n"
            "adds  %0, %0, %3\n"
            "strex %1, %0, [%2]\n"
            : "=&r"(old_v), "=&r"(status)
            : "r"(ptr), "r"(delta)
            : "cc", "memory"
        );
        if (status != 0u) retries++;
    } while (status != 0u);
    return retries;
}

/* Deterministic workload function for parallel map-reduce across N cores */
static inline uint32_t elem_fn(uint32_t idx) {
    uint32_t x = (idx * 0x01010105u) ^ 0x5A5AA5A5u;
    return ((x >> 3) + (idx * 17u)) & 0x000FFFFFu;
}

void IPI_IRQHandler(void) {
    uint32_t cid = FAB_CORE_ID;
    FAB_IPI_CLEAR = (1u << cid);
    uint32_t cmd = FAB_IPC_MBOX(cid, 0);
    uint32_t arg = FAB_IPC_MBOX(cid, 1);
    FAB_IPC_MBOX(cid, 2) = (cmd ^ (arg + (cid * 0x1111u)));
    g_ipi_handled[cid]++;
    __asm volatile ("dsb" ::: "memory");
}

static void participate_all_phases(uint32_t cid, uint32_t ncores) {
    /* Phase 1: Hardware Spinlock Contention Torture (all cores hammer SPINLOCK[0]) */
    while (g_phase_go < 1u) { }
    for (uint32_t i = 0; i < SPIN_ITERS_PER_CORE; i++) {
        hw_spin_lock(0u);
        uint32_t v = g_spin_counter;
        __asm volatile ("nop");
        g_spin_counter = v + 1u;
        hw_spin_unlock(0u);
    }
    atomic_add_ldrex(&g_phase_done_mask, (1u << cid));

    /* Phase 2: Global Exclusive Monitor LDREX / STREX Contention Torture */
    while (g_phase_go < 2u) { }
    uint32_t rcnt = 0;
    for (uint32_t i = 0; i < EXCL_ITERS_PER_CORE; i++) {
        rcnt += atomic_add_ldrex(&g_excl_counter, EXCL_STEP);
    }
    g_excl_retries[cid] = rcnt;
    atomic_add_ldrex(&g_phase_done_mask, (1u << cid));

    /* Phase 3: Data-Parallel Map-Reduce across 0..ncores-1 */
    while (g_phase_go < 3u) { }
    uint32_t sum = 0;
    for (uint32_t i = cid; i < VEC_LEN; i += ncores) {
        sum += elem_fn(i);
    }
    g_partial_sum[cid] = sum;
    __asm volatile ("dsb" ::: "memory");
    atomic_add_ldrex(&g_phase_done_mask, (1u << cid));
}

void secondary_core_main(uint32_t cid) {
    uint32_t ncores = FAB_NUM_CORES;
    NVIC_ISER0 = 0x01u; /* Enable IRQ0 (#16 IPI Doorbell) */
    __asm volatile ("cpsie i" ::: "memory");

    /* Announce secondary core online via Global LDREX/STREX! */
    atomic_add_ldrex(&g_core_online_mask, (1u << cid));

    participate_all_phases(cid, ncores);
    while (1) { __asm volatile ("wfi"); }
}

void bsp_core0_main(void) {
    uint32_t ncores   = FAB_NUM_CORES;
    uint32_t all_mask = (1u << ncores) - 1u;
    uint32_t t0       = FAB_CYCLE_LO;

    SYS_MBOX(0) = 0x52554E21u; /* "RUN!" */
    SYS_MBOX(1) = ncores;

    NVIC_ISER0 = 0x01u;
    __asm volatile ("cpsie i" ::: "memory");
    atomic_add_ldrex(&g_core_online_mask, 1u);

    /* Release secondary cores 1..ncores-1 via LegFabric-MC CORE_BOOT_ENABLE! */
    FAB_BOOT_ARG    = 0xCAFE0000u | ncores;
    FAB_BOOT_ENABLE = all_mask;

    while (g_core_online_mask != all_mask) { }
    SYS_MBOX(2) = g_core_online_mask;

    /* Test IPI Doorbell RPC across all cores (0..ncores-1) */
    for (uint32_t c = 0; c < ncores; c++) {
        FAB_IPC_MBOX(c, 0) = 0xA5A50000u | c;
        FAB_IPC_MBOX(c, 1) = 0x12340000u + c;
    }
    __asm volatile ("dsb" ::: "memory");
    FAB_IPI_SEND = all_mask;

    for (uint32_t c = 0; c < ncores; c++) {
        while (g_ipi_handled[c] == 0u) { }
        uint32_t exp_rpc = (0xA5A50000u | c) ^ ((0x12340000u + c) + (c * 0x1111u));
        if (FAB_IPC_MBOX(c, 2) != exp_rpc) {
            SYS_MBOX(15) = 0xE0010000u | c;
            SYS_MBOX(0)  = 0xFA110001u;
            return;
        }
    }

    /* Run Phases 1, 2, 3 synchronously with all worker cores */
    g_phase_done_mask = 0;
    __asm volatile ("dsb" ::: "memory");
    g_phase_go = 1u;

    /* Core 0 participates in Phase 1, then coordinates Phase 2 and Phase 3 */
    for (uint32_t i = 0; i < SPIN_ITERS_PER_CORE; i++) {
        hw_spin_lock(0u);
        uint32_t v = g_spin_counter;
        __asm volatile ("nop");
        g_spin_counter = v + 1u;
        hw_spin_unlock(0u);
    }
    atomic_add_ldrex(&g_phase_done_mask, 1u);
    while (g_phase_done_mask != all_mask) { }

    g_phase_done_mask = 0;
    __asm volatile ("dsb" ::: "memory");
    g_phase_go = 2u;
    uint32_t r0 = 0;
    for (uint32_t i = 0; i < EXCL_ITERS_PER_CORE; i++) {
        r0 += atomic_add_ldrex(&g_excl_counter, EXCL_STEP);
    }
    g_excl_retries[0] = r0;
    atomic_add_ldrex(&g_phase_done_mask, 1u);
    while (g_phase_done_mask != all_mask) { }

    g_phase_done_mask = 0;
    __asm volatile ("dsb" ::: "memory");
    g_phase_go = 3u;
    uint32_t s0 = 0;
    for (uint32_t i = 0; i < VEC_LEN; i += ncores) {
        s0 += elem_fn(i);
    }
    g_partial_sum[0] = s0;
    atomic_add_ldrex(&g_phase_done_mask, 1u);
    while (g_phase_done_mask != all_mask) { }

    /* Verify all results! */
    uint32_t exp_spin = ncores * SPIN_ITERS_PER_CORE;
    uint32_t exp_excl = ncores * EXCL_ITERS_PER_CORE * EXCL_STEP;
    uint32_t par_sum  = 0, ref_sum = 0, total_retries = 0;
    for (uint32_t c = 0; c < ncores; c++) {
        par_sum       += g_partial_sum[c];
        total_retries += g_excl_retries[c];
    }
    for (uint32_t i = 0; i < VEC_LEN; i++) ref_sum += elem_fn(i);

    SYS_MBOX(3) = g_spin_counter;
    SYS_MBOX(4) = g_excl_counter;
    SYS_MBOX(5) = par_sum;
    SYS_MBOX(6) = ref_sum;
    SYS_MBOX(7) = total_retries;
    SYS_MBOX(8) = FAB_CYCLE_LO - t0;

    if (g_spin_counter != exp_spin) { SYS_MBOX(15) = 0xE0020000u; SYS_MBOX(0) = 0xFA110002u; return; }
    if (g_excl_counter != exp_excl) { SYS_MBOX(15) = 0xE0030000u; SYS_MBOX(0) = 0xFA110003u; return; }
    if (par_sum != ref_sum)         { SYS_MBOX(15) = 0xE0040000u; SYS_MBOX(0) = 0xFA110004u; return; }

    SYS_MBOX(0) = 0x4D435041u; /* "MCPA" = Multi-Core PASS! */
}
