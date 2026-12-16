#ifndef GATE1_H
#define GATE1_H
#include <stdint.h>

typedef struct {
    uint32_t fiq_total;       // +0
    uint32_t fiq_in_irq;      // +4
    uint32_t fiq_in_svc;      // +8
    uint32_t fiq_in_usr;      // +12
    uint32_t fiq_err;         // +16
    uint32_t fiq_final_r8;    // +20
    uint32_t fiq_final_r9;    // +24
    uint32_t fiq_final_r12;   // +28
    uint32_t fiq_final_sp;    // +32
    uint32_t irq_total;       // +36
    uint32_t irq_in_svc;      // +40
    uint32_t irq_in_usr;      // +44
    uint32_t irq_err;         // +48
    uint32_t svc_total;       // +52
    uint32_t svc_from_a32;    // +56
    uint32_t svc_from_t32;    // +60
    uint32_t svc_err;         // +64
    uint32_t usr_err;         // +68
    uint32_t usr_final_acc;   // +72
} gate1_stats_t;

extern volatile gate1_stats_t g_gate1_stats;

uint32_t gate1_test_7mode_isolation(uint32_t *out_dump);
void     gate1_run_nested_torture(uint32_t rounds);
uint32_t gate1_thumb_step(uint32_t x, uint32_t round);
uint32_t gate1_thumb_step_pure(uint32_t x, uint32_t round);

#endif
