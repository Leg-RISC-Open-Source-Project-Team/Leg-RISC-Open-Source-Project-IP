# Radix-Max0Plus · Legv7Max

[中](./RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max0_plus_core.sv)

Single-issue A32 and Thumb core with MMU and VFP. The second decoder lane and integer ALU are omitted. TLB entries drop from 8 to 4 and data cache words from 64 to 16. Area has not been measured.

## Simulation

- QEMU Cortex-A9 · 3,034/3,034
- Independent integer adds · 1,024 / 1024 = **1.00 IPC**
- [`make lockstep`](../../../verification/legv7max/README.md) · [JSON](../../../verification/legv7max/results.json)
