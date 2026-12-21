# Radix-Max9Ultra · Legv7Max

[中](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max9_ultra_core.sv)

## Microarchitecture

4-wide decode / up to 6-issue out-of-order **Legv7Max** flagship core (`max9_core.sv` with `PERFORMANCE=1, ULTRA=1`):

| Parameter | Value |
| :--- | :--- |
| Profile | `Legv7Max` (A32 + T16/T32 Thumb-2 + VFPv3-D16 + VMSAv7 MMU) |
| 128-bit Frontend | 4-wide A32 integer decode & retire on same-page eligible packets; 2-wide fallback for Thumb/complex ops |
| BPU & Prefetch | Compact TAGE (hist 4/12/36/96/192) · 8×16B target-priority prefetch buffer |
| OoO Backend | 64-entry ROB · 4 depth-16 issue queues · **up to 6-issue / 4-retire** (`4.00 IPC` peak) |

[Optional 16-entry store buffer and out-of-order loads · 8 MSHR](../../../verification/legv7max/LSU.md) · `OOO_RAM=1`

## Measured IPC & QEMU Lockstep (XSIM + QEMU Cortex-A9)

All 47 suites (**54,156 / 54,156 instructions**) matched QEMU zero-diff ([results.json](../../../verification/legv7max/results.json)):

| Benchmark | Insts | Cycles | Measured IPC | Max Retire | Max Issue |
| :--- | ---: | ---: | ---: | ---: | ---: |
| `v7_fpscr` | 7 | 27 | **0.26** | 1 | 1 |
| `peak` | 1088 | 275 | **3.96** | 4 | 4 |
| `chain` | 256 | 258 | **0.99** | 1 | 1 |
| `ports` | 146 | 65 | **2.25** | 4 | 6 |
| `fanout` | 226 | 134 | **1.69** | 3 | 5 |
| `pattern` | 529 | 387 | **1.37** | 3 | 4 |
| `branch` | 385 | 199 | **1.93** | 2 | 2 |
| `memory` | 122 | 123 | **0.99** | 2 | 2 |
| `multiply` | 130 | 131 | **0.99** | 3 | 3 |
| `thumb` | 101 | 126 | **0.80** | 2 | 3 |
| `fill` | 194 | 196 | **0.99** | 1 | 2 |
| `page` | 5 | 5 | **1.00** | 1 | 3 |
| `line` | 5 | 7 | **0.71** | 1 | 2 |
| `slot4` | 5 | 5 | **1.00** | 2 | 3 |
| `mixed` | 9 | 10 | **0.90** | 2 | 3 |
| `switch` | 10 | 12 | **0.83** | 2 | 4 |
| `c_arm` | 458 | 333 | **1.38** | 3 | 3 |
| `c_thumb` | 458 | 457 | **1.00** | 2 | 3 |
| `patch` | 8 | 16 | **0.50** | 1 | 2 |
| `v7_rename` | 13 | 11 | **1.18** | 2 | 3 |
| `v7_fmac` | 10 | 28 | **0.36** | 1 | 2 |
| `v7_order` | 5 | 15 | **0.33** | 1 | 0 |
| `v7_pair` | 9 | 32 | **0.28** | 3 | 3 |
| `v7_stack` | 14 | 54 | **0.26** | 1 | 1 |
| `v7_excl` | 11 | 14 | **0.79** | 2 | 3 |
| `v7_mac` | 9 | 21 | **0.43** | 2 | 2 |
| `v7_it` | 11 | 22 | **0.50** | 2 | 2 |
| `v7_ext` | 11 | 9 | **1.22** | 2 | 3 |
| `v7_dsp` | 16 | 25 | **0.64** | 3 | 2 |
| `vfp` | 51 | 107 | **0.48** | 1 | 2 |
| `carry_loop` | 454 | 365 | **1.24** | 2 | 3 |
| rand_a32 × 8 | 24688 | 10515 | **2.35** | 4 | 6 |
| rand_t32 × 8 | 24712 | 12729 | **1.94** | 2 | 4 |
| **Σ 47** | 54156 | 26713 | **2.03** | 4 | 6 |
