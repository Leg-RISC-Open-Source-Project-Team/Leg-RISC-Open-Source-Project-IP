// SPDX-License-Identifier: Apache-2.0
// Unsigned arithmetic keeps wraparound defined on every iteration.
unsigned mix(unsigned x, unsigned n)
{
    unsigned a = 1, b = 7, c = 17;
    do {
        x += a;
        b ^= x;
        c += b;
        a ^= c;
        x ^= c >> 3;
    } while (--n);
    return x + a + b + c;
}
