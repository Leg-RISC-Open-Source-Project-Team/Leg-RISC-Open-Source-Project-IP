# Radix-Max9Performance · Legv7Max

[中](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max9_performance_core.sv)

## Microarchitecture

Lean 2-wide out-of-order **Legv7Max** performance core (`max9_core.sv` with `PERFORMANCE=1, ULTRA=0`):

| Parameter | Value |
| :--- | :--- |
| Profile | `Legv7Max` (A32 + T16/T32 Thumb-2 + VFPv3-D16 + VMSAv7 MMU) |
| Frontend & BPU | 2-wide decode · compact TAGE (128 base + 4×128 tagged, hist 4/12/36/96) · 8×16B prefetch |
| OoO Backend | 32-entry ROB · 4 issue queues (2 INT, 1 BR, 1 MUL/VFP, depth 6 each) |
| Peak Throughput | Observed 4-issue / 2-retire (`2.00 IPC` steady-state ADD window) |

[Optional 4-entry store buffer and out-of-order loads · 2 MSHR](../../../verification/legv7max/LSU.md) · `OOO_RAM=1`

## Measured IPC & QEMU Lockstep (XSIM + QEMU Cortex-A9)

All 19 suites (**4,186 / 4,186 instructions**) matched QEMU zero-diff ([results.json](../../../verification/legv7max/results.json)):

| Benchmark | Insts | Cycles | Measured IPC | Max Retire | Max Issue |
| :--- | ---: | ---: | ---: | ---: | ---: |
| `peak` | 1088 | 547 | **1.99** (win 2.00) | 2 | 3 |
| `chain` | 256 | 258 | **0.99** | 1 | 1 |
| `ports` | 146 | 102 | **1.43** | 2 | 4 |
| `fanout` | 226 | 165 | **1.37** | 2 | 4 |
| `pattern` | 529 | 309 | **1.71** | 2 | 3 |
| `branch` | 385 | 199 | **1.93** | 2 | 2 |
| `memory` | 122 | 219 | **0.56** | 2 | 2 |
| `multiply` | 130 | 131 | **0.99** | 2 | 3 |
| `thumb` | 101 | 126 | **0.80** | 2 | 3 |
| `fill` | 194 | 388 | **0.50** | 1 | 2 |
| `page` | 5 | 8 | **0.62** | 2 | 3 |
| `line` | 5 | 9 | **0.56** | 1 | 3 |
| `slot4` | 5 | 8 | **0.62** | 2 | 3 |
| `mixed` | 9 | 12 | **0.75** | 2 | 3 |
| `switch` | 10 | 14 | **0.71** | 2 | 2 |
| `c_arm` | 458 | 336 | **1.36** | 2 | 3 |
| `c_thumb` | 458 | 457 | **1.00** | 2 | 3 |
| `patch` | 8 | 19 | **0.42** | 1 | 2 |
| `vfp` | 51 | 107 | **0.48** | 1 | 2 |
| **19-Suite Total** | **4186** | **3414** | **1.23** | — | — |
