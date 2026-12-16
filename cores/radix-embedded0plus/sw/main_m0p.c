#include <stdint.h>

#define SYS_MBOX(k)         (*(volatile uint32_t *)(0x40000000u + ((k) * 4u)))
#define FAB_CORE_ID         (*(volatile const uint32_t *)0x50000000u)
#define FAB_BOOT_ENABLE     (*(volatile uint32_t *)0x50000008u)
#define FAB_CYCLE_LO        (*(volatile const uint32_t *)0x50000030u)
#define FAB_SPINLOCK(k)     (*(volatile uint32_t *)(0x50000100u + ((k) * 4u)))
#define FAB_IPI_SEND        (*(volatile uint32_t *)0x50000200u)
#define FAB_IPI_CLEAR       (*(volatile uint32_t *)0x50000204u)

/* Single-Cycle Fast IOPORT (0xD000_0000) */
#define IOP_CORE_ID         (*(volatile const uint32_t *)0xD0000000u)
#define IOP_GPIO_OUT        (*(volatile uint32_t *)0xD0000010u)
#define IOP_GPIO_SET        (*(volatile uint32_t *)0xD0000014u)
#define IOP_GPIO_CLR        (*(volatile uint32_t *)0xD0000018u)
#define IOP_GPIO_XOR        (*(volatile uint32_t *)0xD000001Cu)
#define IOP_GPIO_OE         (*(volatile uint32_t *)0xD0000020u)
#define IOP_WRITES          (*(volatile const uint32_t *)0xD0000024u)

/* PPB / SCB / PMSAv6 MPU (0xE000_E000) */
#define NVIC_ISER           (*(volatile uint32_t *)0xE000E100u)
#define SCB_CPUID           (*(volatile const uint32_t *)0xE000ED00u)
#define SCB_VTOR            (*(volatile uint32_t *)0xE000ED08u)
#define MPU_TYPE            (*(volatile const uint32_t *)0xE000ED90u)
#define MPU_CTRL            (*(volatile uint32_t *)0xE000ED94u)
#define MPU_RNR             (*(volatile uint32_t *)0xE000ED98u)
#define MPU_RBAR            (*(volatile uint32_t *)0xE000ED9Cu)
#define MPU_RASR            (*(volatile uint32_t *)0xE000EDA0u)

extern const uint32_t g_pfnVectors[];
extern void HardFault_SRAM_Handler(void);

volatile uint32_t g_mpu_faults_caught = 0;
static volatile uint32_t g_sram_svc_hits = 0;
static volatile uint32_t g_ipi_hits[2];
static volatile uint32_t g_core1_done = 0;
static volatile uint32_t g_dual_spin_sum = 0;

/* Protected 64-byte arena at 0x2000_0400 for PMSAv6 MPU read-only fault test */
static volatile uint32_t __attribute__((aligned(64))) g_ro_arena[16];

void SVC_ROM_Handler(void) { }

void SVC_SRAM_Handler(void) {
    g_sram_svc_hits += 0x10u; /* Distinct from ROM handler to prove SRAM VTOR relocation! */
}

void IPI_IRQHandler(void) {
    uint32_t cid = IOP_CORE_ID;
    FAB_IPI_CLEAR = (1u << cid);
    g_ipi_hits[cid]++;
}

static inline void spin_lock(void) {
    while (FAB_SPINLOCK(0u) == 0u) { }
    __asm volatile ("dmb" ::: "memory");
}
static inline void spin_unlock(void) {
    __asm volatile ("dmb" ::: "memory");
    FAB_SPINLOCK(0u) = 1u;
}

void core1_main(uint32_t cid) {
    (void)cid;
    NVIC_ISER = 1u;
    __asm volatile ("cpsie i" ::: "memory");

    /* Core 1 atomically sets bit [15:8] via Single-Cycle IOPORT SET! */
    IOP_GPIO_SET = 0x00005A00u;

    for (uint32_t i = 0; i < 300u; i++) {
        spin_lock();
        g_dual_spin_sum++;
        spin_unlock();
    }
    __asm volatile ("dsb" ::: "memory");
    g_core1_done = 1u;
    __asm volatile ("sev");
}

int core0_main(void) {
    /* 1. Check M0+ CPUID (0x4C06_C601) and 8-Region PMSAv6 MPU_TYPE (0x0000_0800) */
    uint32_t cpuid = SCB_CPUID;
    uint32_t mput  = MPU_TYPE;
    SYS_MBOX(1) = cpuid;
    SYS_MBOX(2) = mput;
    if (cpuid != 0x4C06C601u) { SYS_MBOX(0) = 0xFA110001u; return 1; }
    if (mput  != 0x00000800u) { SYS_MBOX(0) = 0xFA110002u; return 1; }

    /* 2. Relocate Vector Table from ROM (0x0000_0000) to SRAM (0x2000_0100) via SCB->VTOR! */
    volatile uint32_t *sram_vtor = (volatile uint32_t *)0x20000100u;
    for (int i = 0; i < 18; i++) sram_vtor[i] = g_pfnVectors[i];
    sram_vtor[3]  = ((uint32_t)&HardFault_SRAM_Handler) | 1u;
    sram_vtor[11] = ((uint32_t)&SVC_SRAM_Handler) | 1u;
    __asm volatile ("dsb" ::: "memory");
    SCB_VTOR = 0x20000100u;
    __asm volatile ("dsb\nisb" ::: "memory");

    __asm volatile ("svc #0");
    if (g_sram_svc_hits != 0x10u) { SYS_MBOX(0) = 0xFA110003u; return 1; }

    /* 3. Test Single-Cycle Dedicated Fast IOPORT (0xD000_0000): 4 consecutive 1-cycle stores = 4 cycles! */
    IOP_GPIO_OE  = 0xFFFFFFFFu;
    IOP_GPIO_OUT = 0x000000A5u;
    uint32_t t0  = FAB_CYCLE_LO;
    IOP_GPIO_SET = 0x11000000u;
    IOP_GPIO_SET = 0x22000000u;
    IOP_GPIO_CLR = 0x01000000u;
    IOP_GPIO_XOR = 0x0F000000u;
    uint32_t dt_iop = FAB_CYCLE_LO - t0;
    /* Expected GPIO_OUT bits[31:24]: ((0x11 | 0x22) & ~0x01) ^ 0x0F = (0x33 & 0xFE) ^ 0x0F = 0x32 ^ 0x0F = 0x3D! */
    SYS_MBOX(3) = dt_iop;
    if ((IOP_GPIO_OUT & 0xFF0000FFu) != 0x3D0000A5u) { SYS_MBOX(0) = 0xFA110004u; return 1; }

    /* 4. Configure PMSAv6 8-Region MPU:
       - Region 0: Full 4GB background R/W + Exec for unprivileged test (SIZE=31, AP=0b011)
       - Region 5 (higher priority overrides Region 0!): g_ro_arena (64B, SIZE=5, AP=0b110 Read-Only!) */
    g_ro_arena[0] = 0xCAFE1234u;
    MPU_RBAR = (0x00000000u) | (1u << 4) | 0u;
    MPU_RASR = (3u << 24) | (31u << 1) | 1u; /* Region 0: 4GB AP=011 Full R/W */

    MPU_RBAR = ((uint32_t)g_ro_arena & ~0x3Fu) | (1u << 4) | 5u;
    MPU_RASR = (1u << 28) | (6u << 24) | (5u << 1) | 1u; /* Region 5: 64B XN=1, AP=110 Read-Only */

    MPU_CTRL = 5u; /* ENABLE=1, PRIVDEFENA=1 */
    __asm volatile ("dsb\nisb" ::: "memory");

    /* Drop to Unprivileged Thread mode (CONTROL.nPRIV = 1):
       - Reading g_ro_arena[0] MUST succeed (0xCAFE1234)
       - Writing g_ro_arena[0] MUST trap precisely to HardFault_SRAM_Handler without modifying g_ro_arena[0]! */
    __asm volatile (
        "movs r0, #1\n"
        "msr  control, r0\n"
        "isb\n"
        ::: "r0", "memory"
    );

    if (g_ro_arena[0] != 0xCAFE1234u) { SYS_MBOX(0) = 0xFA110005u; return 1; }

    /* Deliberate unprivileged write to Read-Only Region 5 -> 16-bit STR traps to HardFault_SRAM_Handler! */
    __asm volatile (
        "movs r1, #99\n"
        "str  r1, [%0, #0]\n"
        :
        : "r"(g_ro_arena)
        : "r1", "memory"
    );

    /* HardFault_SRAM_Handler restored CONTROL=0 (Privileged) and incremented g_mpu_faults_caught! */
    MPU_CTRL = 0u;
    SYS_MBOX(4) = g_mpu_faults_caught;
    if (g_mpu_faults_caught != 1u || g_ro_arena[0] != 0xCAFE1234u) {
        SYS_MBOX(0) = 0xFA110006u;
        return 1;
    }

    /* 5. Wake Secondary M0+ Core 1 via LegFabric-MC, send IPI Doorbells, and run Dual-Core Spinlock torture! */
    NVIC_ISER = 1u;
    __asm volatile ("cpsie i" ::: "memory");
    FAB_BOOT_ENABLE = 0x3u;

    for (uint32_t i = 0; i < 300u; i++) {
        spin_lock();
        g_dual_spin_sum++;
        spin_unlock();
    }
    while (!g_core1_done) { __asm volatile ("wfe"); }

    FAB_IPI_SEND = 0x3u;
    while (g_ipi_hits[0] == 0u || g_ipi_hits[1] == 0u) { }

    SYS_MBOX(5) = g_dual_spin_sum;
    SYS_MBOX(6) = IOP_GPIO_OUT;
    if (g_dual_spin_sum != 600u)        { SYS_MBOX(0) = 0xFA110007u; return 1; }
    if (IOP_GPIO_OUT != 0x3D005AA5u)    { SYS_MBOX(0) = 0xFA110008u; return 1; }

    SYS_MBOX(0) = 0x4D435041u; /* Also asserts LegFabric-MC cluster_pass! */
    SYS_MBOX(7) = 0xE60BCAFEu; /* M0+ Dual-Core Golden Signature! */
    return 0;
}
