#include "gate1.h"

static inline uint32_t thumb_core_math(uint32_t x, uint32_t r) {
    uint32_t a = x ^ (0x54333200u + r * 17u);
    uint32_t d = (r & 15u) + 3u;
    uint32_t q = a / d;
    uint32_t b = __builtin_bswap32(q) + (uint32_t)(uint8_t)(a >> 8);
    if ((b ^ r) & 1u) {
        b = (b * 33u) ^ (a >> 3);
    } else {
        b = (b + 0x9E3779B9u) ^ (q << 2);
    }
    return b;
}

uint32_t gate1_thumb_step(uint32_t x, uint32_t round) {
    uint32_t mid = thumb_core_math(x, round);
    __asm volatile ("svc #2" ::: "memory");
    return thumb_core_math(mid ^ 0xA5A55A5Au, round + 1u);
}

uint32_t gate1_thumb_step_pure(uint32_t x, uint32_t round) {
    uint32_t mid = thumb_core_math(x, round);
    return thumb_core_math(mid ^ 0xA5A55A5Au, round + 1u);
}
