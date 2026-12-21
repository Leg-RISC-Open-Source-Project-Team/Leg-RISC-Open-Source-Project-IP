# Radix-Max9Performance · Legv7Max

[中](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max9_performance_core.sv)

## Microarchitecture

Lean 2-wide out-of-order **Legv7Max** performance core (`max9_core.sv` with `PERFORMANCE=1, ULTRA=0`):

| Parameter | Value |
| :--- | :--- |
| Profile | `Legv7Max` (A32 + T16/T32 Thumb-2 + VFPv3-D16 + VMSAv7 MMU) |
| Frontend & BPU | 2-wide decode · compact TAGE (128 base + 5×128 tagged, hist 4/12/36/96/192) · 8×16B prefetch |
| OoO Backend | 32-entry ROB · 4 issue queues (2 INT, 1 BR, 1 MUL/VFP, depth 12 each) |
| Peak Throughput | Observed 4-issue / 2-retire (`2.00 IPC` steady-state ADD window) |

[Optional 8-entry store buffer and out-of-order loads · 4 MSHR](../../../verification/legv7max/LSU.md) · `OOO_RAM=1`

## Measured IPC & QEMU Lockstep (XSIM + QEMU Cortex-A9)

All 47 suites (**54,156 / 54,156 instructions**) matched QEMU zero-diff ([results.json](../../../verification/legv7max/results.json)):

| Benchmark | Insts | Cycles | Measured IPC | Max Retire | Max Issue |
| :--- | ---: | ---: | ---: | ---: | ---: |
| `v7_fpscr` | 7 | 27 | **0.26** | 1 | 1 |
| `peak` | 1088 | 547 | **1.99** | 2 | 2 |
| `chain` | 256 | 258 | **0.99** | 1 | 1 |
| `ports` | 146 | 87 | **1.68** | 2 | 4 |
| `fanout` | 226 | 165 | **1.37** | 2 | 4 |
| `pattern` | 529 | 309 | **1.71** | 2 | 3 |
| `branch` | 385 | 199 | **1.93** | 2 | 2 |
| `memory` | 122 | 123 | **0.99** | 2 | 2 |
| `multiply` | 130 | 131 | **0.99** | 2 | 3 |
| `thumb` | 101 | 126 | **0.80** | 2 | 3 |
| `fill` | 194 | 196 | **0.99** | 1 | 2 |
| `page` | 5 | 6 | **0.83** | 2 | 2 |
| `line` | 5 | 7 | **0.71** | 1 | 2 |
| `slot4` | 5 | 5 | **1.00** | 2 | 3 |
| `mixed` | 9 | 10 | **0.90** | 2 | 3 |
| `switch` | 10 | 14 | **0.71** | 2 | 3 |
| `c_arm` | 458 | 334 | **1.37** | 2 | 3 |
| `c_thumb` | 458 | 457 | **1.00** | 2 | 3 |
| `patch` | 8 | 16 | **0.50** | 1 | 2 |
| `v7_rename` | 13 | 12 | **1.08** | 2 | 3 |
| `v7_fmac` | 10 | 28 | **0.36** | 1 | 2 |
| `v7_order` | 5 | 15 | **0.33** | 1 | 0 |
| `v7_pair` | 9 | 33 | **0.27** | 2 | 2 |
| `v7_stack` | 14 | 54 | **0.26** | 1 | 1 |
| `v7_excl` | 11 | 14 | **0.79** | 2 | 2 |
| `v7_mac` | 9 | 21 | **0.43** | 2 | 2 |
| `v7_it` | 11 | 22 | **0.50** | 2 | 2 |
| `v7_ext` | 11 | 9 | **1.22** | 2 | 3 |
| `v7_dsp` | 16 | 26 | **0.62** | 2 | 2 |
| `vfp` | 51 | 107 | **0.48** | 1 | 2 |
| `carry_loop` | 454 | 365 | **1.24** | 2 | 3 |
| rand_a32 × 8 | 24688 | 12689 | **1.95** | 2 | 4 |
| rand_t32 × 8 | 24712 | 12729 | **1.94** | 2 | 4 |
| **Σ 47** | 54156 | 29141 | **1.86** | 2 | 4 |
