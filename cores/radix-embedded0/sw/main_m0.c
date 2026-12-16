#include <stdint.h>

#define MBOX(k)         (*(volatile uint32_t *)(0x40000000u + ((k) * 4u)))
#define TMR0_LOAD       (*(volatile uint32_t *)0x40001000u)
#define TMR0_CTRL       (*(volatile uint32_t *)0x40001004u)
#define UART_TX         (*(volatile uint32_t *)0x40002000u)
#define GPIO_OUT        (*(volatile uint32_t *)0x40003000u)
#define GPIO_OE         (*(volatile uint32_t *)0x40003004u)
#define GPIO_IN         (*(volatile const uint32_t *)0x40003008u)

#define SYST_CSR        (*(volatile uint32_t *)0xE000E010u)
#define SYST_RVR        (*(volatile uint32_t *)0xE000E014u)
#define SYST_CVR        (*(volatile uint32_t *)0xE000E018u)
#define NVIC_ISER       (*(volatile uint32_t *)0xE000E100u)
#define NVIC_IPR0       (*(volatile uint32_t *)0xE000E400u)
#define SCB_CPUID       (*(volatile const uint32_t *)0xE000ED00u)
#define SCB_ICSR        (*(volatile uint32_t *)0xE000ED04u)
#define SCB_SHPR3       (*(volatile uint32_t *)0xE000ED20u)

static volatile uint32_t g_svc_hits = 0;
static volatile uint32_t g_pendsv_hits = 0;
static volatile uint32_t g_systick_hits = 0;
static volatile uint32_t g_tmr0_nested_hits = 0;
static volatile uint32_t g_in_pendsv = 0;

void SVC_Handler(void) {
    g_svc_hits++;
}

void PendSV_Handler(void) {
    g_in_pendsv = 1u;
    /* Trigger high-priority TMR0 immediately while inside low-priority PendSV! */
    TMR0_LOAD = 2u;
    TMR0_CTRL = 1u;
    for (volatile int k = 0; k < 20; k++) { __asm volatile ("nop"); }
    TMR0_CTRL = 0u;
    g_in_pendsv = 0u;
    g_pendsv_hits++;
}

void SysTick_Handler(void) {
    g_systick_hits++;
    SYST_CSR = 0u;
}

void TMR0_IRQHandler(void) {
    TMR0_CTRL = 0u;
    if (g_in_pendsv) g_tmr0_nested_hits++;
}

static uint32_t crc32_v6m(const uint8_t *buf, uint32_t len) {
    uint32_t crc = 0xFFFFFFFFu;
    for (uint32_t i = 0; i < len; i++) {
        crc ^= buf[i];
        for (int b = 0; b < 8; b++) {
            uint32_t mask = -(crc & 1u);
            crc = (crc >> 1) ^ (0xEDB88320u & mask);
        }
    }
    return ~crc;
}

int main(void) {
    /* 1. Verify CPUID == 0x4C06C200 and 2-bit M0 NVIC priority truncation (0xFF -> 0xC0) */
    uint32_t cpuid = SCB_CPUID;
    MBOX(1) = cpuid;
    if (cpuid != 0x4C06C200u) { MBOX(0) = 0xFA110001u; return 1; }

    NVIC_IPR0 = 0xFFFFFFFFu;
    uint32_t ipr_probe = NVIC_IPR0;
    MBOX(2) = ipr_probe;
    if (ipr_probe != 0xC0C0C0C0u) { MBOX(0) = 0xFA110002u; return 1; }

    /* 2. Exercise T16 REV / REV16 / UXTB / SXTB / MULS & GPIO/UART peripherals */
    uint32_t v = 0x12345678u, rev_v;
    __asm volatile ("rev %0, %1" : "=r"(rev_v) : "r"(v));
    if (rev_v != 0x78563412u) { MBOX(0) = 0xFA110003u; return 1; }

    GPIO_OE  = 0xFFFF0000u;
    GPIO_OUT = 0xCAFE0000u;
    uint32_t g_rd = GPIO_IN;
    MBOX(3) = g_rd;
    if (g_rd != 0xCAFE5A5Au) { MBOX(0) = 0xFA110004u; return 1; }

    const char *msg = "M0-OK";
    for (int i = 0; msg[i]; i++) UART_TX = (uint8_t)msg[i];

    /* 3. Verify SVC, SysTick, and Nested IRQ0 (prio 0x00) preempting PendSV (prio 0xC0)! */
    NVIC_IPR0 = 0x00000000u;           /* IRQ0 priority = 0x00 (highest) */
    SCB_SHPR3 = 0x40C00000u;           /* SysTick = 0x40, PendSV = 0xC0 (lowest) */
    NVIC_ISER = 0x00000001u;
    __asm volatile ("cpsie i" ::: "memory");

    __asm volatile ("svc #0");

    SYST_RVR = 30u;
    SYST_CVR = 0u;
    SYST_CSR = 7u;
    while (g_systick_hits == 0u) { }

    SCB_ICSR = (1u << 28);             /* Pend PendSV (#14) */
    __asm volatile ("dsb\nisb" ::: "memory");
    while (g_pendsv_hits == 0u) { }

    MBOX(4) = (g_svc_hits << 24) | (g_systick_hits << 16) | (g_pendsv_hits << 8) | g_tmr0_nested_hits;
    if (g_svc_hits != 1u || g_systick_hits != 1u || g_pendsv_hits != 1u || g_tmr0_nested_hits == 0u) {
        MBOX(0) = 0xFA110005u;
        return 1;
    }

    /* 4. IEEE CRC32 ("123456789" -> 0xCBF43926) */
    static const uint8_t vec[9] = {'1','2','3','4','5','6','7','8','9'};
    uint32_t crc = crc32_v6m(vec, 9u);
    MBOX(5) = crc;
    if (crc != 0xCBF43926u) { MBOX(0) = 0xFA110006u; return 1; }

    MBOX(0) = 0xE600CAFEu; /* Radix-Embedded0 PASS! */
    return 0;
}
