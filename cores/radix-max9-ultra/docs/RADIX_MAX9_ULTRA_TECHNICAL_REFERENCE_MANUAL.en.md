# Radix-Max9Ultra · Legv7Max

[中](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max9_ultra_core.sv)

A 16-entry ROB feeds four 6-entry queues for two integer banks, branches and multiply/FP. Memory operations issue at the head.

128-bit fetch. Two extra slots accept eligible unconditional A32 integer operations. Thumb, page crossings and the original instruction cache use the two-wide path. The fourth integer lane shares an issue slot with branches. Up to six issues and four retirements per cycle.

TAGE histories span 4, 12, 36 and 96 bits. Prefetch searches four lines ahead, prioritizing a predicted target. Assert `pf_ready` only for side-effect-free 16-byte instruction reads.

## Simulation

- QEMU Cortex-A9 · 3,034/3,034
- Independent integer adds · 1,024 / 256 = **4.00 IPC**
- [`make lockstep`](../../../verification/legv7max/README.md) · [JSON](../../../verification/legv7max/results.json)
