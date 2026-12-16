/*
 * kernel_vmm_test.c
 * Mainline-Style ARMv7-A Linux Kernel VMM / Trap / Syscall / Lazy-VFP / COW /
 * Preemptive Timer IRQ + User-Space /init Acceptance Suite for Max9 SoC
 */
#include <stdint.h>

/* ==========================================================================
 * High-Half Virtual MMIO Map (VA 0xFF00_0000 -> PA 0xF000_0000 via TTBR1)
 * ========================================================================== */
#define KVA_OFFSET          0xB0000000UL
#define PA_TO_KVA(pa)       ((uint32_t)(pa) + KVA_OFFSET)

#define UART0_THR           (*(volatile uint32_t *)0xFF000000UL)
#define UART0_LSR           (*(volatile uint32_t *)0xFF000014UL)

#define TIMER0_CNT_LO       (*(volatile uint32_t *)0xFF001000UL)
#define TIMER0_LOAD         (*(volatile uint32_t *)0xFF001008UL)
#define TIMER0_CTRL         (*(volatile uint32_t *)0xFF00100CUL)
#define TIMER0_ISTAT        (*(volatile uint32_t *)0xFF001010UL)

#define INTC_ENABLE         (*(volatile uint32_t *)0xFF002004UL)
#define INTC_CLAIM          (*(volatile uint32_t *)0xFF00200CUL)

#define SYS_BOOT_STAGE      (*(volatile uint32_t *)0xFF003000UL)
#define SYS_PASS_MAGIC      (*(volatile uint32_t *)0xFF003004UL)
#define SYS_PERF_CYC        (*(volatile uint32_t *)0xFF003008UL)
#define SYS_PERF_INST       (*(volatile uint32_t *)0xFF00300CUL)
#define SYS_PERF_DUAL       (*(volatile uint32_t *)0xFF003010UL)
#define SYS_PERF_OOO        (*(volatile uint32_t *)0xFF003014UL)
#define SYS_PERF_PTW        (*(volatile uint32_t *)0xFF003018UL)

/* Physical Frame Layout inside 64MB PS DDR3 [0x1000_0000 .. 0x13FF_FFFF] */
#define PA_TTBR1_L1         0x10040000UL
#define PA_TTBR0_L1         0x10048000UL
#define PA_USER_L2          0x1004A000UL

#define PA_USER_CODE        0x10080000UL  /* VA 0x0040_0000 (/init RX)          */
#define PA_USER_STACK       0x10081000UL  /* VA 0x0040_1000 (User Stack RW, XN) */
#define PA_COW_PARENT       0x10082000UL  /* VA 0x0040_2000 initial RO Parent   */
#define PA_COW_CHILD        0x10083000UL  /* VA 0x0040_2000 remapped RW Child   */
#define PA_USER_SHM         0x10084000UL  /* VA 0x0040_3000 (Atomic Lock + IPC) */

#define INIT_PID            1U
#define INIT_ASID           0x2AU
#define INIT_TLS_TP         0x00403F00UL

/* Kernel State Trackers */
static volatile uint32_t g_jiffies        = 0;
static volatile uint32_t g_cow_faults     = 0;
static volatile uint32_t g_vfp_lazy_traps = 0;
static volatile uint32_t g_syscall_count  = 0;

/* Pre-populated Task /init VFPv3 Context (s0=3.5f, s1=4.0f, s2=1.25f) */
static const uint32_t g_init_vfp_ctx[8] = {
    0x40600000UL, /* s0 = 3.5f  */
    0x40800000UL, /* s1 = 4.0f  */
    0x3FA00000UL, /* s2 = 1.25f */
    0x00000000UL,
    0x3F800000UL,
    0x40000000UL,
    0x40400000UL,
    0x40A00000UL
};

extern void enter_user_init(uint32_t entry_va, uint32_t user_sp);
extern void vfp_restore_s0_s7(const uint32_t *ctx);

/* ==========================================================================
 * Kernel Console Output (16550A MMIO32 @ VA 0xFF00_0000 / ttyS0)
 * ========================================================================== */
static void kputc(char c)
{
    if (c == '\n')
        UART0_THR = '\r';
    UART0_THR = (uint32_t)(uint8_t)c;
}

static void kputs(const char *s)
{
    while (*s)
        kputc(*s++);
}

static void kputhex(uint32_t v)
{
    static const char hex[] = "0123456789ABCDEF";
    kputs("0x");
    for (int i = 28; i >= 0; i -= 4)
        kputc(hex[(v >> i) & 0xF]);
}

static void kpanic(const char *msg, uint32_t val)
{
    kputs("[KERNEL PANIC] ");
    kputs(msg);
    kputs(" val=");
    kputhex(val);
    kputc('\n');
    SYS_PASS_MAGIC = 0xDEADBEEFUL;
    for (;;) {}
}

/* ==========================================================================
 * Linux paging_init(): Populate TTBR0 User Page Tables (VA 0x0040_0000..3FFF)
 * ========================================================================== */
static void paging_init_user_task(void)
{
    volatile uint32_t *ttbr0_l1 = (volatile uint32_t *)PA_TO_KVA(PA_TTBR0_L1);
    volatile uint32_t *user_l2  = (volatile uint32_t *)PA_TO_KVA(PA_USER_L2);
    volatile uint32_t *cow_par  = (volatile uint32_t *)PA_TO_KVA(PA_COW_PARENT);
    volatile uint32_t *shm_kva  = (volatile uint32_t *)PA_TO_KVA(PA_USER_SHM);

    /* Initialize Parent COW Page & Shared Lock Page */
    for (int i = 0; i < 1024; i++) {
        cow_par[i] = 0xCAFE0000UL + (uint32_t)i;
        shm_kva[i] = 0;
    }
    cow_par[0] = 0x11223344UL;
    cow_par[1] = 0x55667788UL;

    /* Set TLS data @ VA 0x0040_3F00 (offset 0xF00 in PA_USER_SHM) */
    shm_kva[0xF00 / 4] = 0x7150BEEFUL;

    /*
     * VMSAv7 4KB Small Page L2 Descriptor Format:
     *   [31:12] Physical Page Base
     *   [11]    nG = 1 (Non-Global: tagged with CONTEXTIDR.ASID!)
     *   [9]     AP[2]
     *   [5:4]   AP[1:0]
     *   [1]     1 (Small Page)
     *   [0]     XN (Execute-Never)
     *
     * AP encodings:
     *   AP=010 (AP[2]=0, AP[1:0]=10 -> 0x020): Priv RW, User RO
     *   AP=011 (AP[2]=0, AP[1:0]=11 -> 0x030): Priv RW, User RW
     *   AP=110 (AP[2]=1, AP[1:0]=10 -> 0x220): Priv RO, User RO (COW Read-Only!)
     */
    user_l2[0] = PA_USER_CODE  | 0x800UL | 0x020UL | 0x2UL; /* 0x0040_0000: User RX (nG=1)        */
    user_l2[1] = PA_USER_STACK | 0x800UL | 0x030UL | 0x3UL; /* 0x0040_1000: User RW, XN=1 (nG=1)  */
    user_l2[2] = PA_COW_PARENT | 0x800UL | 0x220UL | 0x3UL; /* 0x0040_2000: COW Read-Only! (nG=1) */
    user_l2[3] = PA_USER_SHM   | 0x800UL | 0x030UL | 0x3UL; /* 0x0040_3000: Shared Lock RW (nG=1) */

    /* Link L2 table into TTBR0 L1[0x004] (VA 0x0040_0000..0x004F_FFFF, Domain 1 = 0x20) */
    ttbr0_l1[4] = PA_USER_L2 | 0x021UL;

    /* Program CONTEXTIDR (PID=1, ASID=0x2A), TPIDRPRW (kernel current), TPIDRURO (user TLS) */
    uint32_t cid  = (INIT_PID << 8) | INIT_ASID;
    uint32_t kcur = 0xC0050000UL;
    uint32_t utls = INIT_TLS_TP;
    __asm__ volatile (
        "mcr p15, 0, %0, c13, c0, 1\n" /* CONTEXTIDR */
        "mcr p15, 0, %1, c13, c0, 4\n" /* TPIDRPRW   */
        "mcr p15, 0, %2, c13, c0, 3\n" /* TPIDRURO   */
        "mcr p15, 0, %0, c8,  c7, 2\n" /* TLBIASID   */
        "dsb\n"
        "isb\n"
        : : "r"(cid), "r"(kcur), "r"(utls) : "memory"
    );
}

/* ==========================================================================
 * Lazy VFP Trap Handler (MODE_UND -> enables FPEXC.EN & restores VFP bank)
 * ========================================================================== */
void do_undef_exception(uint32_t *frame)
{
    uint32_t fpexc = 0;
    __asm__ volatile (".fpu vfpv3-d16\n vmrs %0, fpexc" : "=r"(fpexc));

    if ((fpexc & 0x40000000UL) == 0) {
        /* Enable FPEXC.EN (bit 30) and lazily restore /init's VFPv3 registers! */
        uint32_t en = 0x40000000UL;
        __asm__ volatile (".fpu vfpv3-d16\n vmsr fpexc, %0" : : "r"(en));
        vfp_restore_s0_s7(g_init_vfp_ctx);
        g_vfp_lazy_traps++;
        kputs("[VFP] Lazy FPEXC.EN=0 trap @ PC=");
        kputhex(frame[0]);
        kputs(" -> restored s0..s7 & enabled FPEXC.EN=1\n");
        return;
    }

    kpanic("Unexpected Undefined Instruction!", frame[0]);
}

/* ==========================================================================
 * Data Abort Handler: Linux Copy-on-Write (COW) Page Duplication & PTE Remap
 * ========================================================================== */
void do_data_abort(uint32_t dfsr, uint32_t dfar, uint32_t *frame)
{
    uint32_t fs  = ((dfsr & (1U << 10)) >> 6) | (dfsr & 0xFU);
    uint32_t wnr = (dfsr >> 11) & 1U;

    /* Check for Permission Fault (0x0F = Page Permission Fault) on Write (WnR==1) in COW page */
    if (wnr == 1U && fs == 0x0FU && (dfar & 0xFFFFF000UL) == 0x00402000UL) {
        volatile uint32_t *src_kva = (volatile uint32_t *)PA_TO_KVA(PA_COW_PARENT);
        volatile uint32_t *dst_kva = (volatile uint32_t *)PA_TO_KVA(PA_COW_CHILD);
        volatile uint32_t *user_l2 = (volatile uint32_t *)PA_TO_KVA(PA_USER_L2);

        /* 1. Copy 4KB physical frame from RO Parent to newly allocated Child page */
        for (int i = 0; i < 1024; i++)
            dst_kva[i] = src_kva[i];

        /* 2. Remap L2[2] (VA 0x0040_2000) to PA_COW_CHILD with AP=011 (User RW!) */
        user_l2[2] = PA_COW_CHILD | 0x800UL | 0x030UL | 0x3UL;

        /* 3. Clean D-Cache PTE + invalidate stale RO TLB entry via TLBIMVA! */
        uint32_t pte_va  = (uint32_t)&user_l2[2];
        uint32_t page_va = 0x00402000UL | INIT_ASID;
        __asm__ volatile (
            "mcr p15, 0, %0, c7, c10, 1\n" /* DCCMVAC */
            "dsb\n"
            "mcr p15, 0, %1, c8, c7,  1\n" /* TLBIMVA */
            "dsb\n"
            "isb\n"
            : : "r"(pte_va), "r"(page_va) : "memory"
        );

        g_cow_faults++;
        kputs("[MM/COW] Write-protect fault DFAR=");
        kputhex(dfar);
        kputs(" DFSR=");
        kputhex(dfsr);
        kputs(" -> copied 4KB -> PA 0x10083000 RW & re-executing STR @ ");
        kputhex(frame[0]);
        kputc('\n');
        return;
    }

    kpanic("Unhandled Data Abort!", dfar);
}

void do_prefetch_abort(uint32_t ifsr, uint32_t ifar)
{
    (void)ifsr;
    kpanic("Unhandled Prefetch Abort!", ifar);
}

/* ==========================================================================
 * Preemptive Periodic Tick Timer IRQ Handler (IRQ #0 via INTC)
 * ========================================================================== */
void do_irq_handler(void)
{
    uint32_t irq_id = INTC_CLAIM;
    if (irq_id == 0U) {
        TIMER0_ISTAT = 1U; /* W1C timer interrupt pending bit */
        g_jiffies++;
    }
}

/* ==========================================================================
 * Post-User Kernel Audit & Hardware PASS Sign-Off
 * ========================================================================== */
static void kernel_complete_verification(uint32_t exit_code)
{
    /* Mask IRQs during final kernel sign-off */
    __asm__ volatile ("cpsid i");

    kputs("[KERNEL] /init exited with code ");
    kputhex(exit_code);
    kputc('\n');

    if (exit_code != 0U)
        kpanic("/init returned non-zero error code!", exit_code);

    /* Verify Copy-on-Write Parent vs Child physical isolation! */
    volatile uint32_t *cow_par = (volatile uint32_t *)PA_TO_KVA(PA_COW_PARENT);
    volatile uint32_t *cow_chd = (volatile uint32_t *)PA_TO_KVA(PA_COW_CHILD);
    volatile uint32_t *shm_kva = (volatile uint32_t *)PA_TO_KVA(PA_USER_SHM);

    if (g_cow_faults != 1U)
        kpanic("Expected 1 COW fault!", g_cow_faults);
    if (cow_par[1] != 0x55667788UL)
        kpanic("COW Parent page was corrupted!", cow_par[1]);
    if (cow_chd[0] != 0x11223344UL || cow_chd[1] != 0xC001C0DEUL)
        kpanic("COW Child page mismatch!", cow_chd[1]);

    if (g_vfp_lazy_traps != 1U)
        kpanic("Expected 1 lazy FPEXC.EN VFP switch!", g_vfp_lazy_traps);

    if (shm_kva[0] != 448UL)
        kpanic("LDREX/STREX atomic counter mismatch!", shm_kva[0]);

    if (g_jiffies < 1U)
        kpanic("Periodic timer IRQ did not fire!", g_jiffies);

    SYS_BOOT_STAGE = 0x000000FFUL;
    kputs("[PASS] Linux VMM (TTBR0/TTBR1 N=1) + MODE_USR SVC + COW + Lazy VFP + LDREX/STREX + IRQ ALL VERIFIED!\n");
    kputs("       Jiffies=");
    kputhex(g_jiffies);
    kputs(" DualRetires=");
    kputhex(SYS_PERF_DUAL);
    kputs(" OoOExecs=");
    kputhex(SYS_PERF_OOO);
    kputs(" PTWWalks=");
    kputhex(SYS_PERF_PTW);
    kputc('\n');

    /* Signal Hardware PASS ("LNX9" = 0x4C4E5839) */
    SYS_PASS_MAGIC = 0x4C4E5839UL;
    for (;;) {}
}

/* ==========================================================================
 * EABI Linux System Call Dispatcher (NR_exit=1, NR_write=4, NR_getpid=20)
 * ========================================================================== */
uint32_t do_syscall(uint32_t a0, uint32_t a1, uint32_t a2, uint32_t nr)
{
    g_syscall_count++;
    switch (nr) {
    case 4U: /* sys_write(fd, user_buf_va, len) */
        if (a0 == 1U || a0 == 2U) {
            /* Kernel directly reads user virtual buffer (Domain 1 Client, AP=010/011) */
            const char *ubuf = (const char *)a1;
            for (uint32_t i = 0; i < a2; i++)
                kputc(ubuf[i]);
            return a2;
        }
        return (uint32_t)-1;

    case 20U: /* sys_getpid() */
        return INIT_PID;

    case 1U: /* sys_exit(status) */
        kernel_complete_verification(a0);
        return 0;

    default:
        return (uint32_t)-38; /* -ENOSYS */
    }
}

/* ==========================================================================
 * High-Half Kernel C Entry: start_kernel() @ VA 0xC000_xxxx
 * ========================================================================== */
void start_kernel(uint32_t midr, uint32_t ctr, uint32_t clidr)
{
    SYS_BOOT_STAGE = 0x00000001UL;
    kputs("\nLinux/Max9 6.x Clean-Room VMM Self-Test booting on physical DDR3 0x10000000 -> VA 0xC0000000\n");
    kputs("[CPU0] MIDR=");
    kputhex(midr);
    kputs(" CTR=");
    kputhex(ctr);
    kputs(" CLIDR=");
    kputhex(clidr);
    kputs(" PC=");
    uint32_t cur_pc;
    __asm__ volatile ("mov %0, pc" : "=r"(cur_pc));
    kputhex(cur_pc);
    kputc('\n');

    /* Verify ARMv7 Architecture ID (0xF in MIDR[19:16]) & High-Half Execution (>= 0xC0000000) */
    if (((midr >> 16) & 0xFU) != 0xFU || cur_pc < 0xC0000000UL)
        kpanic("MIDR or High-Half Virtual PC check failed!", cur_pc);

    /* Enable CPACR CP10/CP11 full access, but keep FPEXC.EN = 0 for lazy VFP switching! */
    uint32_t cpacr = 0x00F00000UL;
    uint32_t zero  = 0;
    __asm__ volatile (
        ".fpu vfpv3-d16\n"
        "mcr  p15, 0, %0, c1, c0, 2\n"
        "isb\n"
        "vmsr fpexc, %1\n"
        : : "r"(cpacr), "r"(zero)
    );
    SYS_BOOT_STAGE = 0x00000003UL;

    /* Build User-Space /init Page Tables (TTBR0 @ 0x0040_0000) */
    paging_init_user_task();
    SYS_BOOT_STAGE = 0x00000007UL;

    /* Start Periodic Tick Timer (every 600 cycles) & unmask Timer IRQ0 in INTC */
    INTC_ENABLE = 0x1U;
    TIMER0_LOAD = 600U;
    TIMER0_CTRL = 0x7U; /* Enable | Periodic | IRQ_EN */
    SYS_BOOT_STAGE = 0x0000000FUL;

    kputs("[INIT] Dropping to MODE_USR /init @ VA 0x00400000 (SP=0x00401FF0, ASID=0x2A)...\n");
    enter_user_init(0x00400000UL, 0x00401FF0UL);
}

/* ==========================================================================
 * User-Space /init Application (Runs purely in unprivileged MODE_USR @ 0x0040_xxxx!)
 * ========================================================================== */
extern uint32_t user_syscall3(uint32_t nr, uint32_t a0, uint32_t a1, uint32_t a2);
extern uint32_t user_vfp_compute(void);
extern uint32_t user_atomic_stress(volatile uint32_t *lock_word, uint32_t iters);

static const char u_banner[] __attribute__((section(".user_rodata"))) =
    "[/init MODE_USR] Hello from unprivileged user space via EABI SVC sys_write!\n";

__attribute__((section(".user_text"), noinline))
uint32_t user_init_main(void)
{
    /* 1. Confirm unprivileged execution & TLS registers (TPIDRURO / TPIDRURW) */
    uint32_t tp_ro = 0, tp_rw_rd = 0;
    uint32_t tp_rw_wr = 0x12345678UL;
    __asm__ volatile (
        "mrc p15, 0, %0, c13, c0, 3\n" /* Read TPIDRURO (glibc __aeabi_read_tp) */
        "mcr p15, 0, %2, c13, c0, 2\n" /* Write TPIDRURW in MODE_USR */
        "mrc p15, 0, %1, c13, c0, 2\n" /* Read back TPIDRURW */
        : "=r"(tp_ro), "=r"(tp_rw_rd) : "r"(tp_rw_wr)
    );
    if (tp_ro != 0x00403F00UL || tp_rw_rd != 0x12345678UL)
        return 10U;
    if (*(volatile uint32_t *)tp_ro != 0x7150BEEFUL)
        return 11U;

    /* 2. EABI SVC System Calls: sys_getpid (20) & sys_write (4) */
    uint32_t pid = user_syscall3(20U, 0, 0, 0);
    if (pid != 1U)
        return 20U;
    uint32_t nwritten = user_syscall3(4U, 1U, (uint32_t)u_banner, sizeof(u_banner) - 1U);
    if (nwritten != (sizeof(u_banner) - 1U))
        return 21U;

    /* 3. Copy-on-Write (COW) Read-Only Shared Page Fault & Transparent STR Re-Execution */
    volatile uint32_t *cow_va = (volatile uint32_t *)0x00402000UL;
    if (cow_va[0] != 0x11223344UL || cow_va[1] != 0x55667788UL)
        return 30U;

    /* THIS STORE FAULTS TO MODE_ABT -> kernel duplicates 4KB page -> remaps RW -> re-executes STR! */
    cow_va[1] = 0xC001C0DEUL;

    if (cow_va[0] != 0x11223344UL || cow_va[1] != 0xC001C0DEUL || cow_va[512] != (0xCAFE0000UL + 512U))
        return 31U;

    /* 4. Lazy VFPv3-D16 Context Switch (FPEXC.EN=0 -> MODE_UND -> VLDMIA + FPEXC.EN=1 -> re-execute!) */
    uint32_t f32_bits = user_vfp_compute();
    if (f32_bits != 0x41960000UL) /* 1.25f + 3.5f*4.0f + 3.5f = 18.75f */
        return 40U;

    /* 5. LDREX / STREX / CLREX Preemption-Safe Atomic Lock Stress (64 * 7 = 448) */
    uint32_t final_cnt = user_atomic_stress((volatile uint32_t *)0x00403000UL, 64U);
    if (final_cnt != 448UL)
        return 50U;

    return 0U; /* ALL USER-MODE TESTS PASSED! */
}
