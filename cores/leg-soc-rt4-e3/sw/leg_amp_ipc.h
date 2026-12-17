#ifndef LEG_AMP_IPC_H
#define LEG_AMP_IPC_H
#include <stdint.h>

#define AMP_SHM_BASE      0x30000000u
#define AMP_BRIDGE_BASE   0x30002000u

#define DB_E3_TO_RT4_SET  (*(volatile uint32_t *)(AMP_BRIDGE_BASE + 0x00u))
#define DB_E3_TO_RT4_CLR  (*(volatile uint32_t *)(AMP_BRIDGE_BASE + 0x04u))
#define DB_RT4_TO_E3_SET  (*(volatile uint32_t *)(AMP_BRIDGE_BASE + 0x08u))
#define DB_RT4_TO_E3_CLR  (*(volatile uint32_t *)(AMP_BRIDGE_BASE + 0x0Cu))
#define HW_SPINLOCK(n)      (*(volatile uint32_t *)(AMP_BRIDGE_BASE + 0x10u + ((n) * 4u)))
#define HW_SPINLOCK_STAT(n) (*(volatile uint32_t *)(AMP_BRIDGE_BASE + 0x20u + ((n) * 4u)))
#define GLOBAL_CYC          (*(volatile uint32_t *)(AMP_BRIDGE_BASE + 0x30u))
#define SYS_MBOX(k)         (*(volatile uint32_t *)(AMP_BRIDGE_BASE + 0x40u + ((k) * 4u)))

typedef struct {
    volatile uint32_t seq;
    volatile uint32_t cmd;
    volatile uint32_t payload;
    volatile uint32_t crc;
    volatile uint32_t t_send;
} amp_msg_t;

typedef struct {
    volatile uint32_t rt4_ready;
    volatile uint32_t e3_ready;
    volatile uint32_t tx_head;      /* E3 -> RT4 */
    volatile uint32_t tx_tail;
    volatile uint32_t rx_head;      /* RT4 -> E3 */
    volatile uint32_t rx_tail;
    volatile uint32_t shared_lock_cnt;
    volatile uint32_t max_fiq_lat;
    volatile uint32_t min_fiq_lat;
    amp_msg_t         e3_to_rt4[8];
    amp_msg_t         rt4_to_e3[8];
} amp_channel_t;

#define AMP_CH ((amp_channel_t *)AMP_SHM_BASE)

static inline void amp_lock(uint32_t id, uint32_t owner_id) {
    do {
        HW_SPINLOCK(id) = owner_id;
        __asm volatile("nop\nnop":::"memory");
    } while (HW_SPINLOCK_STAT(id) != owner_id);
}
static inline void amp_unlock(uint32_t id) {
    HW_SPINLOCK(id) = 0u;
}
static inline uint32_t amp_crc32(uint32_t a, uint32_t b, uint32_t c) {
    uint32_t x = a ^ 0xA5A55A5Au;
    x = (x << 5) ^ (x >> 3) ^ (b * 0x9E3779B1u);
    x = (x << 7) ^ (x >> 11) ^ (c ^ 0x3C6EF372u);
    return x;
}
#endif
