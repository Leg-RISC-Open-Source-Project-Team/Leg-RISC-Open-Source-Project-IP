// SPDX-License-Identifier: Apache-2.0
#include "coremark.h"
#include <stdarg.h>

volatile ee_s32 seed1_volatile, seed2_volatile, seed3_volatile = 0x66;
volatile ee_s32 seed4_volatile = ITERATIONS, seed5_volatile;
ee_u32 default_num_contexts = 1;
static volatile unsigned *const mailbox = (volatile unsigned *)0x4003ff00;
void portable_init(core_portable *p, int *argc, char **argv) { p->portable_id = 1; }
void start_time(void) { mailbox[0] = 1; }
void stop_time(void) { mailbox[0] = 2; }
CORE_TICKS get_time(void) { return mailbox[7]; }
// The RTL harness reports cycles. Never synthesize a passing 10-second run.
secs_ret time_in_secs(CORE_TICKS ticks) { return ticks / 100000000u; }
void portable_fini(core_portable *p) { mailbox[0] = 3; }

int ee_printf(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    if (fmt[0]=='s' && fmt[1]=='e' && fmt[2]=='e')
        mailbox[1] = va_arg(ap,int);
    if (fmt[0]=='[' && fmt[4]=='c' && fmt[5]=='r' && fmt[6]=='c') {
        (void)va_arg(ap,int);
        int crc = va_arg(ap,int);
        if (fmt[7]=='l') mailbox[2] = crc;
        if (fmt[7]=='m') mailbox[3] = crc;
        if (fmt[7]=='s') mailbox[4] = crc;
        if (fmt[7]=='f') mailbox[5] = crc;
    }
    va_end(ap);
    return 0;
}
