#include <stdint.h>

uint32_t gate4_thumb_burst(uint32_t acc, uint32_t *buf) {
    uint64_t pair = ((uint64_t)(acc ^ 0x12345678u) << 32) | (uint64_t)(acc + 0x55u);
    *(volatile uint64_t *)(buf + 8) = pair;
    uint64_t rd = *(volatile uint64_t *)(buf + 8);
    uint32_t q = ((uint32_t)rd ^ (uint32_t)(rd >> 32)) / 29u;
    return acc ^ q;
}
