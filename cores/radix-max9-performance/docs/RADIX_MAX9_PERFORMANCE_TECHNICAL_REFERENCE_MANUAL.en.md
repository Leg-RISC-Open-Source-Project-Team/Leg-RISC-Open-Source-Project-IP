# Radix-Max9Performance · Legv7Max

[中](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max9_performance_core.sv)

## Microarchitecture

Lean 2-wide out-of-order **Legv7Max** performance core (`max9_core.sv` with `PERFORMANCE=1, ULTRA=0`):

| Parameter | Value |
| :--- | :--- |
| Profile | `Legv7Max` (A32 + T16/T32 Thumb-2 + VFPv3-D16 + VMSAv7 MMU) |
| Frontend & BPU | 2-wide decode · compact TAGE (128 base + 4×128 tagged, hist 4/12/36/96) · 8×16B prefetch |
| OoO Backend | 16-entry ROB · 4 issue queues (2 INT, 1 BR, 1 MUL/VFP, depth 6 each) |
| Peak Throughput | Up to 4-issue / 2-retire (`2.00 IPC` steady-state ADD window) |

## Measured IPC & QEMU Lockstep (XSIM + QEMU Cortex-A9)

All 10 suites (**3,034 / 3,034 instructions**) matched QEMU zero-diff ([results.json](../../../verification/legv7max/results.json)):

| Benchmark | Insts | Cycles | Measured IPC | Max Retire | Max Issue |
| :--- | ---: | ---: | ---: | ---: | ---: |
| `peak` | 1088 | 547 | **1.99** (win 2.00) | 2 | 3 |
| `chain` | 256 | 258 | **0.99** | 1 | 1 |
| `ports` | 146 | 102 | **1.43** | 2 | 4 |
| `fanout` | 226 | 165 | **1.37** | 2 | 4 |
| `pattern` | 529 | 309 | **1.71** | 2 | 3 |
| `branch` | 385 | 199 | **1.93** | 2 | 2 |
| `memory` | 122 | 219 | **0.56** | 2 | 2 |
| `multiply` | 130 | 131 | **0.99** | 2 | 2 |
| `thumb` | 101 | 126 | **0.80** | 2 | 3 |
| `vfp` | 51 | 107 | **0.48** | 1 | 2 |
| **10-Suite Total** | **3034** | **2163** | **1.40** | — | — |
