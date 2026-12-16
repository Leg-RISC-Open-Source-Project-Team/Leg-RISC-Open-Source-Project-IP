#ifndef GATE2_H
#define GATE2_H
#include <stdint.h>

typedef struct {
    uint32_t expect_kind;   // 1=UND, 2=PABT, 3=DABT
    uint32_t expect_fsr;
    uint32_t expect_far;
    uint32_t expect_thumb;  // 0 or 1
    uint32_t fix_rgn;       // region 0..7 to update
    uint32_t fix_drsr;      // if != 0xFFFFFFFF, write DRSR
    uint32_t fix_dracr;     // if != 0xFFFFFFFF, write DRACR
    uint32_t check_mem_addr;// if non-zero, verify *addr == check_mem_val before fixing!
    uint32_t check_mem_val;
    uint32_t seen_count;
    uint32_t last_fsr;
    uint32_t last_far;
    uint32_t last_lr;
    uint32_t last_spsr;
    uint32_t err_flags;
} mpu_trap_expect_t;

extern volatile mpu_trap_expect_t g_trap;

void     mpu_set_region(uint32_t rgn, uint32_t bar, uint32_t sr, uint32_t acr);
void     mpu_get_region(uint32_t rgn, uint32_t *bar, uint32_t *sr, uint32_t *acr);
uint32_t cp15_read_mpuir(void);
uint32_t cp15_read_sctlr(void);
void     cp15_write_sctlr(uint32_t v);
uint32_t usr_try_mrc_sctlr(void);
uint32_t call_addr_r0(uint32_t fn_addr, uint32_t arg0);
void     thumb_write32(uint32_t addr, uint32_t val);

/* Run main in MODE_SYS (0x1F) so switching <-> MODE_USR (0x10) shares exact SP & LR! */
static inline void enter_usr_mode(void) {
    __asm volatile ("cps #0x10 \n isb" ::: "memory");
}

static inline void elevate_sys_mode(void) {
    __asm volatile ("svc #0 \n isb" ::: "memory");
}

#endif
