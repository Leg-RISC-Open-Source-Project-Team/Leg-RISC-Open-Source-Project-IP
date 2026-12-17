#include "leg_amp_ipc.h"

#define NVIC_ISER0 (*(volatile uint32_t *)0xE000E100u)

static volatile uint32_t g_rx_ok = 0u;
static volatile uint32_t g_rx_err = 0u;

void e3_doorbell_isr(void) {
    DB_RT4_TO_E3_CLR = 1u;
    while (AMP_CH->rx_tail != AMP_CH->rx_head) {
        uint32_t idx = AMP_CH->rx_tail & 7u;
        uint32_t seq = AMP_CH->rt4_to_e3[idx].seq;
        uint32_t cmd = AMP_CH->rt4_to_e3[idx].cmd;
        uint32_t pay = AMP_CH->rt4_to_e3[idx].payload;
        uint32_t crc = AMP_CH->rt4_to_e3[idx].crc;

        uint32_t orig_pay = 0x1000u + (seq * 17u);
        uint32_t exp_pay  = (orig_pay * 3u) + (seq ^ 0x5Au);
        if (crc == amp_crc32(seq, cmd, pay) && pay == exp_pay)
            g_rx_ok++;
        else
            g_rx_err++;
        AMP_CH->rx_tail++;
    }
}

int e3_housekeeping_main(void) {
    AMP_CH->tx_head = 0u;
    AMP_CH->rx_tail = 0u;
    AMP_CH->shared_lock_cnt = 0u;

    /* Enable LegVIC IRQ #0 for RT4 -> E3 doorbell */
    NVIC_ISER0 = 1u;
    __asm volatile("cpsie i":::"memory");

    while (AMP_CH->rt4_ready != 0x52543400u) { }
    AMP_CH->e3_ready = 0x45330000u;

    /* 1. 64x Concurrent Hardware Spinlock Stress against RT4 (Total = 128) */
    for (uint32_t i = 0; i < 64u; i++) {
        amp_lock(0u, 2u);
        AMP_CH->shared_lock_cnt++;
        amp_unlock(0u);
    }

    /* 2. Send 32 CRC-Protected Real-Time Frames to RT4 via FIQ Doorbell */
    for (uint32_t seq = 0; seq < 32u; seq++) {
        while ((AMP_CH->tx_head - AMP_CH->tx_tail) >= 4u) { }
        uint32_t idx = AMP_CH->tx_head & 7u;
        uint32_t pay = 0x1000u + (seq * 17u);
        AMP_CH->e3_to_rt4[idx].seq     = seq;
        AMP_CH->e3_to_rt4[idx].cmd     = 0x00000001u;
        AMP_CH->e3_to_rt4[idx].payload = pay;
        AMP_CH->e3_to_rt4[idx].crc     = amp_crc32(seq, 1u, pay);
        AMP_CH->e3_to_rt4[idx].t_send  = GLOBAL_CYC;
        AMP_CH->tx_head++;
        DB_E3_TO_RT4_SET = 1u;
    }

    while ((g_rx_ok + g_rx_err) < 32u) { }
    while (AMP_CH->shared_lock_cnt < 128u) { }

    SYS_MBOX(4) = g_rx_ok;
    SYS_MBOX(5) = g_rx_err;
    SYS_MBOX(6) = AMP_CH->shared_lock_cnt;
    if (g_rx_ok == 32u && g_rx_err == 0u && AMP_CH->shared_lock_cnt == 128u) {
        SYS_MBOX(0) = 0x5234E301u;
    } else {
        SYS_MBOX(0) = 0xFA11E300u | g_rx_err;
    }
    return 0;
}
