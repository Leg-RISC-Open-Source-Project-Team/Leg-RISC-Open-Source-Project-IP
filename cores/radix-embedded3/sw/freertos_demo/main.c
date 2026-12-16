/* main.c - Embedded3 FreeRTOS acceptance test
 *
 *  Task A, B : priority 1, never block (except short delays) -> SysTick/PendSV time slicing
 *  Task C    : priority 3, blocks on a queue fed by TMR0 IRQ (xQueueSendFromISR + portYIELD_FROM_ISR)
 *  TMR0 IRQ  : priority 0x60 (below configMAX_SYSCALL_INTERRUPT_PRIORITY) -> may call FreeRTOS API
 *  TMR1 IRQ  : priority 0x20 (above the BASEPRI threshold) -> must never be masked by FreeRTOS
 */
#include <stdint.h>
#include "FreeRTOS.h"
#include "task.h"
#include "queue.h"

extern void xPortSysTickHandler( void );   /* defined in unmodified GCC/ARM_CM3/port.c */
#define MBOX        ( ( volatile uint32_t * ) 0x40000000u )
#define TMR0_LOAD   ( *( volatile uint32_t * ) 0x40001000u )
#define TMR0_CTRL   ( *( volatile uint32_t * ) 0x40001004u )
#define TMR1_LOAD   ( *( volatile uint32_t * ) 0x40001010u )
#define TMR1_CTRL   ( *( volatile uint32_t * ) 0x40001014u )
#define SOC_CYCLES  ( *( volatile uint32_t * ) 0x40001020u )
#define NVIC_ISER0  ( *( volatile uint32_t * ) 0xE000E100u )
#define NVIC_IPR    ( ( volatile uint8_t * ) 0xE000E400u )

enum
{
    MB_SIG = 0, MB_CNT_A, MB_CNT_B, MB_CNT_C, MB_TICK, MB_TX_CNT, MB_TX_CRC, MB_RX_CRC,
    MB_ERR, MB_TICK_VIOL, MB_IRQ1, MB_IRQ1_NEST, MB_IRQ1_BASEPRI, MB_HWM_MIN, MB_TX_FAIL, MB_FAIL_INFO,
    MB_PASS_CYC, MB_RX_CNT, MB_HWM_A, MB_HWM_B, MB_HWM_C, MB_HWM_IDLE, MB_AB_SWITCH, MB_PRIO_READBACK,
    MB_IDLE_CNT, MB_ISR0_NEST, MB_CHECKS, MB_ALIVE_CYC, MB_SNAP_TXCRC, MB_SNAP_RXCRC
};

#define SIG_RUN     0x52554E21u     /* "RUN!" */
#define SIG_PASS    0x50415353u     /* "PASS" */
#define SIG_FAIL    0xFA110000u
#define RUN_TICKS   600u            /* 600 ticks x 2000 cycles = 1.2 M cycles */
#define ALL_CHECKS  0x3FFFu

typedef struct { uint32_t seq; uint32_t val; } item_t;

static QueueHandle_t xQ;
static TaskHandle_t hA, hB, hC;
static volatile uint32_t g_nest, cntA, cntB, cntC, idle_cnt, done;
static volatile uint32_t tx_cnt, tx_fail, rx_cnt, rx_err;
static volatile uint32_t tx_crc = 0xFFFFFFFFu, rx_crc = 0xFFFFFFFFu;
static volatile uint32_t irq1_cnt, irq1_nest, irq1_bp, isr0_nest, tick_viol, ab_switch, prio_rb;

static uint32_t mix( uint32_t x )
{
    x ^= x >> 16; x *= 0x7feb352dU;
    x ^= x >> 15; x *= 0x846ca68bU;
    x ^= x >> 16;
    return x;
}

static uint32_t crc32_word( uint32_t crc, uint32_t w )
{
    for( int i = 0; i < 32; i++ )
    {
        uint32_t b = ( crc ^ ( w >> i ) ) & 1u;
        crc = ( crc >> 1 ) ^ ( b ? 0xEDB88320u : 0u );
    }
    return crc;
}

/* ------------------------------------------------------------------ ISRs */
void SysTick_Wrapper( void )
{
    g_nest++;
    xPortSysTickHandler();
    g_nest--;
}

void TMR0_IRQHandler( void )
{
    static uint32_t seq;
    BaseType_t woken = pdFALSE;
    item_t it;

    g_nest++;
    if( g_nest > 1u ) { isr0_nest++; }       /* preempted the SysTick handler */

    it.seq = seq;
    it.val = mix( seq );
    if( xQueueSendFromISR( xQ, &it, &woken ) == pdPASS )
    {
        tx_crc = crc32_word( crc32_word( tx_crc, it.seq ), it.val );
        tx_cnt++;
        seq++;
    }
    else
    {
        tx_fail++;
    }
    MBOX[ MB_TX_CNT ] = tx_cnt;
    MBOX[ MB_TX_CRC ] = tx_crc;
    MBOX[ MB_TX_FAIL ] = tx_fail;
    MBOX[ MB_ISR0_NEST ] = isr0_nest;
    g_nest--;
    portYIELD_FROM_ISR( woken );
}

void TMR1_IRQHandler( void )
{
    uint32_t bp;
    __asm volatile ( "mrs %0, basepri" : "=r" ( bp ) );
    irq1_cnt++;
    if( g_nest != 0u ) { irq1_nest++; }      /* nested inside SysTick / TMR0 handler */
    if( bp != 0u )     { irq1_bp++; }        /* fired while FreeRTOS held BASEPRI */
    MBOX[ MB_IRQ1 ] = irq1_cnt;
    MBOX[ MB_IRQ1_NEST ] = irq1_nest;
    MBOX[ MB_IRQ1_BASEPRI ] = irq1_bp;
}

/* ------------------------------------------------------------------ hooks */
void vAssertCalled( unsigned long ulLine )
{
    taskDISABLE_INTERRUPTS();
    MBOX[ MB_FAIL_INFO ] = ulLine;
    MBOX[ MB_SIG ] = SIG_FAIL | 0xA5u;
    for( ; ; ) { }
}

void vApplicationStackOverflowHook( TaskHandle_t xTask, char * pcTaskName )
{
    ( void ) xTask;
    MBOX[ MB_FAIL_INFO ] = ( uint32_t ) pcTaskName[ 0 ];
    MBOX[ MB_SIG ] = SIG_FAIL | 0x50u;
    for( ; ; ) { }
}

void vApplicationMallocFailedHook( void )
{
    MBOX[ MB_SIG ] = SIG_FAIL | 0x4Du;
    for( ; ; ) { }
}

void vApplicationIdleHook( void )
{
    idle_cnt++;
    __asm volatile ( "wfi" );
}

/* ------------------------------------------------------------------ checks */
static void final_check( void )
{
    UBaseType_t ha, hb, hc, hi, hmin;
    uint32_t checks = 0;

    done = 1;
    TMR0_CTRL = 0;                 /* stop the producer, let Task C drain the queue */
    vTaskSuspend( hB );            /* suspend B briefly so Idle task (WFI) also gets scheduled */
    vTaskDelay( 4 );
    vTaskResume( hB );
    MBOX[ MB_SNAP_TXCRC ] = tx_crc;
    MBOX[ MB_SNAP_RXCRC ] = rx_crc;

    ha = uxTaskGetStackHighWaterMark( hA );
    hb = uxTaskGetStackHighWaterMark( hB );
    hc = uxTaskGetStackHighWaterMark( hC );
    hi = uxTaskGetStackHighWaterMark( xTaskGetIdleTaskHandle() );
    hmin = ha;
    if( hb < hmin ) { hmin = hb; }
    if( hc < hmin ) { hmin = hc; }
    if( hi < hmin ) { hmin = hi; }
    MBOX[ MB_HWM_A ] = ha; MBOX[ MB_HWM_B ] = hb; MBOX[ MB_HWM_C ] = hc;
    MBOX[ MB_HWM_IDLE ] = hi; MBOX[ MB_HWM_MIN ] = hmin;
    MBOX[ MB_IDLE_CNT ] = idle_cnt;
    MBOX[ MB_AB_SWITCH ] = ab_switch;

    if( rx_err == 0u )                              { checks |= 1u << 0;  }
    if( rx_cnt == tx_cnt && rx_crc == tx_crc )      { checks |= 1u << 1;  }
    if( tx_cnt >= 100u )                            { checks |= 1u << 2;  }
    if( tick_viol == 0u )                           { checks |= 1u << 3;  }
    if( cntA > 1000u && cntB > 1000u )              { checks |= 1u << 4;  }
    if( ab_switch >= 50u )                          { checks |= 1u << 5;  }
    if( irq1_cnt > 100u )                           { checks |= 1u << 6;  }
    if( irq1_bp > 0u )                              { checks |= 1u << 7;  }
    if( irq1_nest > 0u )                            { checks |= 1u << 8;  }
    if( hmin >= 16u )                               { checks |= 1u << 9;  }
    if( prio_rb == 0xF0u )                          { checks |= 1u << 10; }
    if( SOC_CYCLES >= 1000000u )                    { checks |= 1u << 11; }
    if( idle_cnt > 0u )                             { checks |= 1u << 12; }
    if( isr0_nest > 0u )                            { checks |= 1u << 13; }

    MBOX[ MB_CHECKS ] = checks;
    MBOX[ MB_PASS_CYC ] = SOC_CYCLES;
    MBOX[ MB_SIG ] = ( checks == ALL_CHECKS ) ? SIG_PASS : ( SIG_FAIL | ( ~checks & ALL_CHECKS ) );

    TMR0_CTRL = 1;                 /* keep everything running for the liveness check */
}

/* ------------------------------------------------------------------ tasks */
static void taskA( void * p )
{
    uint32_t lastB = 0;
    ( void ) p;
    for( ; ; )
    {
        cntA++;
        if( cntB != lastB ) { lastB = cntB; ab_switch++; }
        if( ( cntA & 0x3Fu ) == 0u )
        {
            MBOX[ MB_CNT_A ] = cntA;
            MBOX[ MB_AB_SWITCH ] = ab_switch;
            MBOX[ MB_ALIVE_CYC ] = SOC_CYCLES;
            MBOX[ MB_IDLE_CNT ] = idle_cnt;
        }
        if( ( cntA & 0x1FFu ) == 0u ) { vTaskDelay( 3 ); }
        if( !done && xTaskGetTickCount() >= RUN_TICKS ) { final_check(); }
    }
}

static void taskB( void * p )
{
    TickType_t last = 0;
    ( void ) p;
    for( ; ; )
    {
        TickType_t t;
        cntB++;
        t = xTaskGetTickCount();
        if( t < last ) { tick_viol++; }
        last = t;
        if( ( cntB & 0x3Fu ) == 0u )
        {
            MBOX[ MB_CNT_B ] = cntB;
            MBOX[ MB_TICK ] = t;
            MBOX[ MB_TICK_VIOL ] = tick_viol;
        }
        if( ( cntB & 0x1FFu ) == 0u ) { vTaskDelay( 3 ); }
    }
}

static void taskC( void * p )
{
    uint32_t expect = 0;
    item_t it;
    ( void ) p;

    TMR0_CTRL = 1;                 /* start the producer only once the scheduler runs */
    for( ; ; )
    {
        if( xQueueReceive( xQ, &it, portMAX_DELAY ) == pdPASS )
        {
            if( it.seq != expect || it.val != mix( it.seq ) ) { rx_err++; }
            expect = it.seq + 1u;
            rx_crc = crc32_word( crc32_word( rx_crc, it.seq ), it.val );
            rx_cnt++;
            cntC++;
            MBOX[ MB_RX_CNT ] = rx_cnt;
            MBOX[ MB_RX_CRC ] = rx_crc;
            MBOX[ MB_CNT_C ] = cntC;
            MBOX[ MB_ERR ] = rx_err;
        }
    }
}

int main( void )
{
    MBOX[ MB_SIG ] = SIG_RUN;

    /* Probe implemented priority bits like FreeRTOS does: expect 0xF0 */
    NVIC_IPR[ 2 ] = 0xFFu;
    prio_rb = NVIC_IPR[ 2 ];
    NVIC_IPR[ 2 ] = 0u;
    MBOX[ MB_PRIO_READBACK ] = prio_rb;

    xQ = xQueueCreate( 8, sizeof( item_t ) );
    xTaskCreate( taskA, "A", 160, NULL, 1, &hA );
    xTaskCreate( taskB, "B", 160, NULL, 1, &hB );
    xTaskCreate( taskC, "C", 192, NULL, 3, &hC );

    NVIC_IPR[ 0 ] = 0x60u;         /* TMR0: may call FromISR API   */
    NVIC_IPR[ 1 ] = 0x20u;         /* TMR1: above BASEPRI threshold */
    TMR0_LOAD = 3331u;
    TMR1_LOAD = 1777u;
    NVIC_ISER0 = 0x3u;
    TMR1_CTRL = 1u;

    vTaskStartScheduler();

    MBOX[ MB_SIG ] = SIG_FAIL | 0x5Cu;
    for( ; ; ) { }
}
