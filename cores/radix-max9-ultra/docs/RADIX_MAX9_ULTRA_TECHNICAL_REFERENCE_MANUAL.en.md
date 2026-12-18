# Radix-Max9Ultra · Legv7Max

[中](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max9_ultra_core.sv)

## Microarchitecture

4-wide decode / up to 6-issue out-of-order **Legv7Max** flagship core (`max9_core.sv` with `PERFORMANCE=1, ULTRA=1`):

| Parameter | Value |
| :--- | :--- |
| Profile | `Legv7Max` (A32 + T16/T32 Thumb-2 + VFPv3-D16 + VMSAv7 MMU) |
| 128-bit Frontend | 4-wide A32 integer decode & retire on same-page eligible packets; 2-wide fallback for Thumb/complex ops |
| BPU & Prefetch | Compact TAGE (hist 4/12/36/96) · 8×16B target-priority prefetch buffer |
| OoO Backend | 16-entry ROB · 4 depth-6 issue queues · **up to 6-issue / 4-retire** (`4.00 IPC` peak) |

## Measured IPC & QEMU Lockstep (XSIM + QEMU Cortex-A9)

All 10 suites (**3,034 / 3,034 instructions**) matched QEMU zero-diff ([results.json](../../../verification/legv7max/results.json)):

| Benchmark | Insts | Cycles | Measured IPC | Max Retire | Max Issue |
| :--- | ---: | ---: | ---: | ---: | ---: |
| `peak` | 1088 | 275 | **3.96** (win 4.00) | 4 | 4 |
| `chain` | 256 | 258 | **0.99** | 1 | 1 |
| `ports` | 146 | 85 | **1.72** | 4 | 6 |
| `fanout` | 226 | 134 | **1.69** | 2 | 5 |
| `pattern` | 529 | 309 | **1.71** | 2 | 3 |
| `branch` | 385 | 199 | **1.93** | 2 | 2 |
| `memory` | 122 | 219 | **0.56** | 2 | 2 |
| `multiply` | 130 | 131 | **0.99** | 2 | 2 |
| `thumb` | 101 | 126 | **0.80** | 2 | 3 |
| `vfp` | 51 | 107 | **0.48** | 1 | 2 |
| **10-Suite Total** | **3034** | **1843** | **1.65** | — | — |
