#include "leg_amp_ipc.h"

static volatile uint32_t g_fiq_frames = 0u;

void rt4_fiq_handler(void) {
    uint32_t t_now = GLOBAL_CYC;
    DB_E3_TO_RT4_CLR = 1u;

    while (AMP_CH->tx_tail != AMP_CH->tx_head) {
        uint32_t idx = AMP_CH->tx_tail & 7u;
        uint32_t seq = AMP_CH->e3_to_rt4[idx].seq;
        uint32_t cmd = AMP_CH->e3_to_rt4[idx].cmd;
        uint32_t pay = AMP_CH->e3_to_rt4[idx].payload;
        uint32_t crc = AMP_CH->e3_to_rt4[idx].crc;
        uint32_t ts  = AMP_CH->e3_to_rt4[idx].t_send;

        uint32_t lat = t_now - ts;
        if (lat < AMP_CH->min_fiq_lat) AMP_CH->min_fiq_lat = lat;
        if (lat > AMP_CH->max_fiq_lat) AMP_CH->max_fiq_lat = lat;

        /* Verify incoming CRC32 and compute real-time control output */
        uint32_t resp_pay = (crc == amp_crc32(seq, cmd, pay)) ? ((pay * 3u) + (seq ^ 0x5Au)) : 0xBAD00000u;
        uint32_t ridx = AMP_CH->rx_head & 7u;
        AMP_CH->rt4_to_e3[ridx].seq     = seq;
        AMP_CH->rt4_to_e3[ridx].cmd     = cmd | 0x80000000u;
        AMP_CH->rt4_to_e3[ridx].payload = resp_pay;
        AMP_CH->rt4_to_e3[ridx].crc     = amp_crc32(seq, cmd | 0x80000000u, resp_pay);
        AMP_CH->rt4_to_e3[ridx].t_send  = GLOBAL_CYC;
        AMP_CH->rx_head++;
        AMP_CH->tx_tail++;
        g_fiq_frames++;
        DB_RT4_TO_E3_SET = 1u;
    }
}

int rt4_realtime_main(void) {
    AMP_CH->min_fiq_lat = 0xFFFFFFFFu;
    AMP_CH->max_fiq_lat = 0u;
    AMP_CH->tx_tail = 0u;
    AMP_CH->rx_head = 0u;
    AMP_CH->rt4_ready = 0x52543400u;

    /* Enable FIQ on Radix-RT4 */
    __asm volatile("cpsie f":::"memory");

    /* Wait until E3 is online, then participate in 64x atomic hardware spinlock stress */
    while (AMP_CH->e3_ready != 0x45330000u) { }
    for (uint32_t i = 0; i < 64u; i++) {
        amp_lock(0u, 1u);
        AMP_CH->shared_lock_cnt++;
        amp_unlock(0u);
    }

    /* Service all 32 real-time frames via deterministic FIQ */
    while (g_fiq_frames < 32u) { }
    SYS_MBOX(1) = g_fiq_frames;
    SYS_MBOX(2) = AMP_CH->min_fiq_lat;
    SYS_MBOX(3) = AMP_CH->max_fiq_lat;
    return 0;
}
