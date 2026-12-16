/* startup.c - Embedded3 MCU vector table, reset, fault handlers, tiny libc */
#include <stdint.h>

extern uint32_t _estack, _sidata, _sdata, _edata, _sbss, _ebss;
extern int main( void );

/* FreeRTOS GCC/ARM_CM3 port handlers (unmodified port.c) */
extern void vPortSVCHandler( void );
extern void xPortPendSVHandler( void );
extern void xPortSysTickHandler( void );

/* Application handlers (main.c) */
extern void SysTick_Wrapper( void );
extern void TMR0_IRQHandler( void );
extern void TMR1_IRQHandler( void );

void Reset_Handler( void );
void Default_Handler( void );
void HardFault_Handler( void );

#define MBOX ( ( volatile uint32_t * ) 0x40000000u )

typedef void ( *vec_t )( void );

__attribute__( ( section( ".isr_vector" ), used ) )
const vec_t g_vectors[ 24 ] =
{
    ( vec_t ) &_estack,       /*  0 initial MSP */
    Reset_Handler,            /*  1 */
    Default_Handler,          /*  2 NMI */
    HardFault_Handler,        /*  3 */
    Default_Handler,          /*  4 MemManage */
    Default_Handler,          /*  5 BusFault */
    Default_Handler,          /*  6 UsageFault */
    0, 0, 0, 0,               /*  7-10 */
    vPortSVCHandler,          /* 11 SVCall */
    Default_Handler,          /* 12 DebugMon */
    0,                        /* 13 */
    xPortPendSVHandler,       /* 14 PendSV */
    SysTick_Wrapper,          /* 15 SysTick */
    TMR0_IRQHandler,          /* 16 IRQ0 */
    TMR1_IRQHandler,          /* 17 IRQ1 */
    Default_Handler, Default_Handler, Default_Handler,
    Default_Handler, Default_Handler, Default_Handler
};

void Reset_Handler( void )
{
    uint32_t * src = &_sidata;
    uint32_t * dst = &_sdata;

    while( dst < &_edata ) { *dst++ = *src++; }
    for( dst = &_sbss; dst < &_ebss; ) { *dst++ = 0u; }

    main();
    for( ; ; ) { }
}

void Default_Handler( void )
{
    uint32_t ipsr;
    __asm volatile ( "mrs %0, ipsr" : "=r" ( ipsr ) );
    MBOX[ 15 ] = ipsr;
    MBOX[ 0 ] = 0xFA1100DDu;
    for( ; ; ) { }
}

__attribute__( ( used ) ) void hardfault_report( uint32_t * frame )
{
    MBOX[ 15 ] = frame[ 6 ];          /* stacked PC */
    MBOX[ 0 ] = 0xFA11004Fu;
    for( ; ; ) { }
}

__attribute__( ( naked ) ) void HardFault_Handler( void )
{
    __asm volatile (
        " mrs r0, msp           \n"
        " tst lr, #4            \n"
        " beq 1f                \n"
        " mrs r0, psp           \n"
        "1: b hardfault_report  \n" );
}

/* Minimal libc used by the FreeRTOS kernel (byte-wise: no unaligned accesses) */
void * memcpy( void * d, const void * s, __SIZE_TYPE__ n )
{
    unsigned char * dd = d;
    const unsigned char * ss = s;
    while( n-- ) { *dd++ = *ss++; }
    return d;
}

void * memset( void * d, int c, __SIZE_TYPE__ n )
{
    unsigned char * dd = d;
    while( n-- ) { *dd++ = ( unsigned char ) c; }
    return d;
}
