#include <stdint.h>
#define SYS_MBOX(k)   (*(volatile uint32_t *)(0x40000000u + ((k) * 4u)))
#define FAB_CYCLE_LO  (*(volatile const uint32_t *)0x50000030u)
#define IOP_GPIO_OUT  (*(volatile uint32_t *)0xD0000010u)
#define IOP_GPIO_SET  (*(volatile uint32_t *)0xD0000014u)
#define IOP_GPIO_CLR  (*(volatile uint32_t *)0xD0000018u)
#define IOP_GPIO_XOR  (*(volatile uint32_t *)0xD000001Cu)
#define IOP_GPIO_OE   (*(volatile uint32_t *)0xD0000020u)
#define SCB_CPUID     (*(volatile const uint32_t *)0xE000ED00u)
#define SCB_VTOR      (*(volatile uint32_t *)0xE000ED08u)
#define MPU_TYPE      (*(volatile const uint32_t *)0xE000ED90u)
#define MPU_CTRL      (*(volatile uint32_t *)0xE000ED94u)
#define MPU_RBAR      (*(volatile uint32_t *)0xE000ED9Cu)
#define MPU_RASR      (*(volatile uint32_t *)0xE000EDA0u)

extern const uint32_t g_pfnVectors[];
extern void HardFault_SRAM_Handler(void);
volatile uint32_t g_mpu_faults_caught = 0;
static volatile uint32_t g_sram_svc_hits = 0;
static volatile uint32_t __attribute__((aligned(64))) g_ro_arena[16];

void SVC_ROM_Handler(void) { }
void IPI_IRQHandler(void)  { }
void core1_main(uint32_t c){ (void)c; }
void SVC_SRAM_Handler(void){ g_sram_svc_hits += 0x10u; }

int core0_main(void) {
    uint32_t cpuid = SCB_CPUID, mput = MPU_TYPE;
    SYS_MBOX(1) = cpuid; SYS_MBOX(2) = mput;
    if (cpuid != 0x4C06C601u || mput != 0x00000800u) { SYS_MBOX(0) = 0xFA110001u; return 1; }

    volatile uint32_t *sv = (volatile uint32_t *)0x20000100u;
    for (int i = 0; i < 18; i++) sv[i] = g_pfnVectors[i];
    sv[3]  = ((uint32_t)&HardFault_SRAM_Handler) | 1u;
    sv[11] = ((uint32_t)&SVC_SRAM_Handler) | 1u;
    __asm volatile ("dsb" ::: "memory");
    SCB_VTOR = 0x20000100u;
    __asm volatile ("dsb\nisb\nsvc #0" ::: "memory");
    if (g_sram_svc_hits != 0x10u) { SYS_MBOX(0) = 0xFA110002u; return 1; }

    IOP_GPIO_OE  = 0xFFFFFFFFu;
    IOP_GPIO_OUT = 0x00005AA5u;
    uint32_t t0  = FAB_CYCLE_LO;
    IOP_GPIO_SET = 0x11000000u;
    IOP_GPIO_SET = 0x22000000u;
    IOP_GPIO_CLR = 0x01000000u;
    IOP_GPIO_XOR = 0x0F000000u;
    SYS_MBOX(3)  = FAB_CYCLE_LO - t0;
    if (IOP_GPIO_OUT != 0x3D005AA5u) { SYS_MBOX(0) = 0xFA110003u; return 1; }

    g_ro_arena[0] = 0xCAFE1234u;
    MPU_RBAR = 0x00000010u; MPU_RASR = (3u << 24) | (31u << 1) | 1u;
    MPU_RBAR = ((uint32_t)g_ro_arena & ~0x3Fu) | 0x15u;
    MPU_RASR = (1u << 28) | (6u << 24) | (5u << 1) | 1u;
    MPU_CTRL = 5u;
    __asm volatile ("dsb\nisb\nmovs r0, #1\nmsr control, r0\nisb" ::: "r0", "memory");
    if (g_ro_arena[0] != 0xCAFE1234u) { SYS_MBOX(0) = 0xFA110004u; return 1; }
    __asm volatile ("movs r1, #99\nstr r1, [%0, #0]\n" :: "r"(g_ro_arena) : "r1", "memory");
    MPU_CTRL = 0u;
    SYS_MBOX(4) = g_mpu_faults_caught;
    if (g_mpu_faults_caught != 1u || g_ro_arena[0] != 0xCAFE1234u) { SYS_MBOX(0) = 0xFA110005u; return 1; }

    SYS_MBOX(5) = IOP_GPIO_OUT;
    SYS_MBOX(0) = 0xE60BCAFEu;
    return 0;
}
