# Radix-Max9Performance · Legv7Max

[中](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max9_performance_core.sv)

A 16-entry ROB feeds four 6-entry queues for two integer banks, branches and multiply/FP. Memory operations issue at the head.

Two-wide decode and retirement. A separate branch port runs alongside integer work.

TAGE histories span 4, 12, 36 and 96 bits. Prefetch searches four lines ahead, prioritizing a predicted target. Assert `pf_ready` only for side-effect-free 16-byte instruction reads.

## Simulation

- QEMU Cortex-A9 · 3,034/3,034
- Independent integer adds · 1,024 / 512 = **2.00 IPC**
- [`make lockstep`](../../../verification/legv7max/README.md) · [JSON](../../../verification/legv7max/results.json)
