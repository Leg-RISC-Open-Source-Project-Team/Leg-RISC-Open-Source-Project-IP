/*
 * head.S
 * ARMv7-A Linux-Style Kernel Bootstrap, paging_init Trampoline,
 * Relocated High-Half Exception Vectors (0xC000_0000 via VBAR),
 * SRS/CPS/STM^/LDM^/RFE Exception Stubs, and MODE_USR /init Launchpad.
 */
    .syntax unified
    .arch armv7-a
    .fpu vfpv3-d16
    .arm

/* ==========================================================================
 * 1. Exception Vector Table @ VA 0xC000_0000 (PA 0x1000_0000 at Reset)
 * ========================================================================== */
    .section .vectors, "ax"
    .globl _vectors_start
_vectors_start:
    b   __stext_phys        /* +0x00: Reset (PC-relative works at PA 0x10000000) */
    b   vector_und          /* +0x04: Undefined Instruction / Lazy FPEXC.EN Trap */
    b   vector_svc          /* +0x08: Supervisor Call (EABI Linux Syscalls)      */
    b   vector_pabt         /* +0x0C: Prefetch Abort                             */
    b   vector_dabt         /* +0x10: Data Abort (COW Write-Protection Fault)    */
    nop                     /* +0x14: Reserved                                   */
    b   vector_irq          /* +0x18: IRQ (Preemptive Tick Timer via INTC)       */
    b   vector_fiq          /* +0x1C: FIQ                                        */

/* ==========================================================================
 * 2. Physical Bootstrap Entry (head.S: MMU OFF @ PA 0x1000_00xx)
 * ========================================================================== */
    .section .head.text, "ax"
    .globl __stext_phys
__stext_phys:
    cpsid aif, #0x13                /* Ensure SVC mode, interrupts masked */

    /* Temporary physical stack @ PA 0x1003_F000 */
    movw  sp, #0xF000
    movt  sp, #0x1003

    /* Enable L1 I-Cache & Branch Predictor early during physical bootstrap (just like zImage head.S!) */
    mrc   p15, 0, r0, c1, c0, 0
    orr   r0, r0, #0x1800           /* SCTLR.I (12) | SCTLR.Z (11) */
    mcr   p15, 0, r0, c1, c0, 0
    isb

    /* Audit CP15 ID Registers before enabling MMU (Linux lookup_processor_type) */
    mrc   p15, 0, r4, c0, c0, 0     /* MIDR   */
    mrc   p15, 0, r5, c0, c0, 1     /* CTR    */
    mrc   p15, 0, r6, c0, c0, 5     /* MPIDR  */
    mrc   p15, 1, r7, c0, c0, 1     /* CLIDR  */
    mrc   p15, 1, r8, c0, c0, 0     /* CCSIDR */

    /* Clear TTBR1 Master Kernel L1 Table (16KB @ PA 0x1004_0000..0x1004_3FFF) using 16B STMIA */
    movw  r0, #0x0000
    movt  r0, #0x1004
    movw  r1, #0x4000
    add   r1, r0, r1
    mov   r2, #0
    mov   r3, #0
    mov   r9, #0
    mov   r10, #0
1:  stmia r0!, {r2, r3, r9, r10}
    cmp   r0, r1
    blo   1b

    /* Clear TTBR0 Process L1 Table (8KB @ PA 0x1004_8000..0x1004_9FFF) + L2 @ 0x1004_A000 */
    movw  r0, #0x8000
    movt  r0, #0x1004
    movw  r1, #0x3000
    add   r1, r0, r1
2:  stmia r0!, {r2, r3, r9, r10}
    cmp   r0, r1
    blo   2b

    /*
     * Populate TTBR1 (PA 0x1004_0000) High-Half Kernel Direct Map:
     *   VA 0xC000_0000..0xC03F_FFFF (4x 1MB Global Sections) -> PA 0x1000_0000..0x103F_FFFF
     *   Descriptor: Section(2'b10) | Domain 0 | AP=3'b001 (Priv RW, User No-Access) | nG=0 = 0x0402
     */
    movw  r0, #0x0000
    movt  r0, #0x1004               /* r0 = TTBR1 base 0x1004_0000 */
    movw  r3, #0x3000               /* L1 index 0xC00 * 4 = 0x3000 */
    add   r3, r0, r3
    movw  r1, #0x0402
    movt  r1, #0x1000               /* PA 0x1000_0000 | Priv-RW Global Section */
    str   r1, [r3, #0]              /* VA 0xC000_0000 -> PA 0x1000_0000 */
    add   r1, r1, #0x00100000
    str   r1, [r3, #4]              /* VA 0xC010_0000 -> PA 0x1010_0000 */
    add   r1, r1, #0x00100000
    str   r1, [r3, #8]              /* VA 0xC020_0000 -> PA 0x1020_0000 */
    add   r1, r1, #0x00100000
    str   r1, [r3, #12]             /* VA 0xC030_0000 -> PA 0x1030_0000 */

    /* Map Kernel Virtual MMIO Section: VA 0xFF00_0000 -> PA 0xF000_0000 (Priv RW, XN=1, Global) */
    movw  r3, #0x3FC0               /* L1 index 0xFF0 * 4 = 0x3FC0 */
    add   r3, r0, r3
    movw  r1, #0x0412               /* AP=001, XN=1 (bit 4), Section=10 */
    movt  r1, #0xF000
    str   r1, [r3, #0]

    /* Populate TTBR0 (PA 0x1004_8000) Temporary Identity Section for Turn-On Trampoline:
     * VA 0x1000_0000 (L1 index 0x100 * 4 = 0x0400) -> PA 0x1000_0000
     */
    movw  r0, #0x8000
    movt  r0, #0x1004               /* r0 = TTBR0 base 0x1004_8000 */
    movw  r1, #0x0402
    movt  r1, #0x1000
    str   r1, [r0, #0x400]

    /* Configure VMSAv7 TTBCR (N=1: 2GB TTBR0 / 2GB TTBR1 split!), TTBR0, TTBR1, DACR */
    mov   r1, #1
    mcr   p15, 0, r1, c2, c0, 2     /* TTBCR = 1 (N=1 split at 0x8000_0000) */
    mcr   p15, 0, r0, c2, c0, 0     /* TTBR0 = 0x1004_8000 */
    movw  r0, #0x0000
    movt  r0, #0x1004
    mcr   p15, 0, r0, c2, c0, 1     /* TTBR1 = 0x1004_0000 */

    mov   r1, #0x0005               /* Domain 0 (Kernel) = Client, Domain 1 (User) = Client */
    mcr   p15, 0, r1, c3, c0, 0     /* DACR */

    mov   r1, #0
    mcr   p15, 0, r1, c13, c0, 1    /* CONTEXTIDR = 0 during boot */
    mcr   p15, 0, r1, c7, c5, 0     /* ICIALLU */
    mcr   p15, 0, r1, c7, c5, 6     /* BPIALL  */
    mcr   p15, 0, r1, c8, c7, 0     /* TLBIALL */
    dsb
    isb

    /* Enable MMU (M=1), D-Cache (C=1), Branch Predictor (Z=1), I-Cache (I=1) */
    mrc   p15, 0, r0, c1, c0, 0
    movw  r1, #0x1805               /* I(12) | Z(11) | C(2) | M(0) */
    orr   r0, r0, r1
    bic   r0, r0, #0x2000           /* V=0: use VBAR instead of 0xFFFF_0000 */
    mcr   p15, 0, r0, c1, c0, 0
    isb

    /* Leap from physical 0x1000_xxxx into High-Half Virtual Kernel 0xC000_xxxx! */
    ldr   pc, =__mmap_switched

/* ==========================================================================
 * 3. High-Half Virtual Kernel Entry (__mmap_switched @ VA 0xC000_xxxx)
 * ========================================================================== */
    .section .text, "ax"
__mmap_switched:
    /* Relocate VBAR to High-Half Virtual Vector Base 0xC000_0000 */
    ldr   r0, =_vectors_start
    mcr   p15, 0, r0, c12, c0, 0    /* VBAR = 0xC000_0000 */
    isb

    /* Set up banked virtual kernel stacks for ABT, UND, IRQ, and SVC */
    cps   #0x17                     /* MODE_ABT */
    ldr   sp, =0xC003C000
    cps   #0x1B                     /* MODE_UND */
    ldr   sp, =0xC003D000
    cps   #0x12                     /* MODE_IRQ */
    ldr   sp, =0xC003E000
    cps   #0x13                     /* MODE_SVC */
    ldr   sp, =0xC003F000

    /* Remove temporary 0x1000_0000 identity mapping from TTBR0 & flush TLBIMVA! */
    ldr   r0, =0xC0048400           /* Kernel VA of TTBR0_L1[0x100] */
    mov   r1, #0
    str   r1, [r0]
    mcr   p15, 0, r0, c7, c10, 1    /* DCCMVAC */
    dsb
    movw  r0, #0x0000
    movt  r0, #0x1000
    mcr   p15, 0, r0, c8, c7, 1     /* TLBIMVA(0x1000_0000) */
    dsb
    isb

    /* Zero Kernel .bss */
    ldr   r0, =__bss_start
    ldr   r1, =__bss_end
    mov   r2, #0
3:  cmp   r0, r1
    strlo r2, [r0], #4
    blo   3b

    /* Pass boot-audited MIDR & CTR to C start_kernel(midr, ctr, clidr) */
    mov   r0, r4
    mov   r1, r5
    mov   r2, r7
    bl    start_kernel
4:  b     4b

/* ==========================================================================
 * 4. Linux-Style Exception Stubs (SRSDB / CPS / STM^ / LDM^ / RFEIA)
 * ========================================================================== */

/* Undefined Instruction / Lazy VFP Handler (MODE_UND -> SRSDB #0x13 -> CPS #0x13 -> RFEIA) */
vector_und:
    sub   lr, lr, #4                /* Point back to faulting VFP instruction */
    srsdb sp!, #0x13                /* Push {fault_pc, spsr_und} onto SVC stack! */
    cpsid i, #0x13                  /* Switch to MODE_SVC */
    push  {r0-r12, lr}
    add   r0, sp, #56               /* Pointer to {fault_pc, spsr} frame */
    bl    do_undef_exception
    pop   {r0-r12, lr}
    rfeia sp!                       /* Atomic Return From Exception! */

/* Data Abort / Copy-on-Write Handler (MODE_ABT -> SRSDB #0x13 -> CPS #0x13 -> STM^/LDM^ -> RFEIA) */
vector_dabt:
    sub   lr, lr, #8                /* Point back to faulting Load/Store */
    srsdb sp!, #0x13                /* Push {fault_pc, spsr_abt} onto SVC stack! */
    cpsid i, #0x13                  /* Switch to MODE_SVC */
    sub   sp, sp, #60
    str   r0, [sp, #0]              /* Save user r0 without clobbering unbanked r12! */
    add   r0, sp, #4
    stmia r0, {r1-lr}^              /* Save MODE_USR r1..r14 via STM ^ ! */
    push  {lr}                      /* Preserve SVC lr across C call */
    mrc   p15, 0, r0, c5, c0, 0     /* r0 = DFSR */
    mrc   p15, 0, r1, c6, c0, 0     /* r1 = DFAR */
    add   r2, sp, #64               /* r2 = pointer to {fault_pc, spsr} */
    bl    do_data_abort
    pop   {lr}
    add   r0, sp, #4
    ldmia r0, {r1-lr}^              /* Restore MODE_USR r1..r14 via LDM ^ ! */
    ldr   r0, [sp, #0]              /* Restore user r0 */
    add   sp, sp, #60
    rfeia sp!                       /* Re-execute faulting instruction in MODE_USR! */

/* Prefetch Abort Handler */
vector_pabt:
    sub   lr, lr, #4
    srsdb sp!, #0x13
    cpsid i, #0x13
    mrc   p15, 0, r0, c5, c0, 1     /* IFSR */
    mrc   p15, 0, r1, c6, c0, 2     /* IFAR */
    bl    do_prefetch_abort
1:  b     1b

/* Preemptive IRQ Handler (MODE_IRQ -> SRSDB #0x13 -> CPS #0x13 -> RFEIA) */
vector_irq:
    sub   lr, lr, #4
    srsdb sp!, #0x13
    cpsid i, #0x13
    push  {r0-r3, r12, lr}
    bl    do_irq_handler
    pop   {r0-r3, r12, lr}
    rfeia sp!

vector_fiq:
    subs  pc, lr, #4

/* EABI SVC System Call Handler (exercises LDMIA sp!, {r0-r12, pc}^ exception return!) */
vector_svc:
    push  {r0-r12, lr}              /* 14 words: [sp+0]=r0 .. [sp+52]=lr_svc */
    mrs   r11, spsr
    sub   sp, sp, #8
    mov   r12, sp
    stmia r12, {sp, lr}^            /* Save sp_usr, lr_usr */
    push  {r11}                     /* Save spsr_svc */
    ldr   r3, [sp, #40]             /* Saved r7 (EABI syscall number) at offset 12 + 7*4 = 40 */
    bl    do_syscall                /* do_syscall(r0, r1, r2, r7) -> returns r0 */
    pop   {r11}
    mov   r12, sp
    ldmia r12, {sp, lr}^            /* Restore sp_usr, lr_usr */
    add   sp, sp, #8
    msr   spsr_cxsf, r11
    str   r0, [sp, #0]              /* Write syscall return value into user r0 slot */
    ldmia sp!, {r0-r12, pc}^        /* Return to MODE_USR via LDM ^ with PC! */

/* ==========================================================================
 * 5. Kernel Helper: Drop to MODE_USR (/init @ VA 0x0040_0000) via RFEIA
 *    void enter_user_init(uint32_t entry_va, uint32_t user_sp);
 * ========================================================================== */
    .globl enter_user_init
enter_user_init:
    /* Set user SP via LDM ^ before dropping to MODE_USR */
    sub   sp, sp, #8
    str   r1, [sp, #0]              /* sp_usr */
    mov   r2, #0
    str   r2, [sp, #4]              /* lr_usr */
    mov   r12, sp
    ldmia r12, {sp, lr}^
    add   sp, sp, #8

    /* Build 2-word RFE frame {entry_va, CPSR=0x00000010 (MODE_USR, IRQ enabled!)} */
    mov   r2, #0x10                 /* MODE_USR (0x10), I=0 (IRQs unmasked!), F=0, T=0 */
    push  {r0, r2}                  /* [sp+0] = entry_va, [sp+4] = user CPSR */
    rfeia sp!

/* VFP Context Restore Helper called by Lazy VFP Undef Handler */
    .globl vfp_restore_s0_s7
vfp_restore_s0_s7:
    vldmia r0, {s0-s7}
    bx     lr

/* ==========================================================================
 * 6. User-Space /init Entry & Helpers (Linked @ VA 0x0040_0000, PA 0x1008_0000)
 * ========================================================================== */
    .section .user_entry, "ax"
    .globl _user_init_entry
_user_init_entry:
    bl    user_init_main
    /* Invoke sys_exit(r0) via EABI SVC #0 (r7 = 1) */
    mov   r7, #1
    svc   #0
1:  b     1b

    .section .user_text, "ax"
    .globl user_syscall3
user_syscall3:
    /* r0=nr, r1=a0, r2=a1, r3=a2 -> EABI r7=nr, r0=a0, r1=a1, r2=a2 */
    push  {r7, lr}
    mov   r7, r0
    mov   r0, r1
    mov   r1, r2
    mov   r2, r3
    svc   #0
    pop   {r7, pc}

    /* User-mode VFP workload: triggers FPEXC.EN=0 lazy trap on first instruction! */
    .globl user_vfp_compute
user_vfp_compute:
    /* Kernel pre-loaded task VFP state: s0=3.5f, s1=4.0f, s2=1.25f (restored lazily on trap!) */
    vmla.f32 s2, s0, s1             /* TRAPS on FPEXC.EN=0 -> kernel restores s0..s7 -> re-executes: s2 = 1.25 + 14.0 = 15.25f */
    vadd.f32 s3, s2, s0             /* Runs OoO with FPEXC.EN=1: s3 = 15.25 + 3.5 = 18.75f (0x41960000) */
    vcmp.f32 s3, s2
    vmrs     APSR_nzcv, FPSCR
    movle    r0, #0
    vmovgt   r0, s3                 /* Returns 0x41960000 if 18.75f > 15.25f */
    bx       lr

    /* User-mode LDREX / STREX / CLREX atomic stress test */
    .globl user_atomic_stress
user_atomic_stress:
    /* r0 = pointer to shared lock counter word @ VA 0x0040_3000, r1 = iterations */
    /* Step A: Verify CLREX explicitly aborts an armed LDREX reservation! */
    ldrex r2, [r0]
    add   r2, r2, #99
    clrex
    strex r3, r2, [r0]              /* MUST fail (r3 == 1) because CLREX cleared excl_armed! */
    cmp   r3, #1
    movne r0, #-1
    bxne  lr

    /* Step B: Preemption-safe LDREX/STREX atomic +7 loop under active Timer IRQs */
1:   subs  r1, r1, #1
    blt   3f
2:  ldrex r2, [r0]
    add   r2, r2, #7
    strex r3, r2, [r0]
    cmp   r3, #0
    bne   2b                        /* Retry if preempted by Timer IRQ between LDREX and STREX! */
    dmb
    b     1b
3:  ldr   r0, [r0]
    bx    lr
