# Radix-Max9Ultra · Legv7Max

[中](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max9_ultra_core.sv)

## Microarchitecture

4-wide decode / up to 6-issue out-of-order **Legv7Max** flagship core (`max9_core.sv` with `PERFORMANCE=1, ULTRA=1`):

| Parameter | Value |
| :--- | :--- |
| Profile | `Legv7Max` (A32 + T16/T32 Thumb-2 + VFPv3-D16 + VMSAv7 MMU) |
| 128-bit Frontend | 4-wide A32 integer decode & retire on same-page eligible packets; 2-wide fallback for Thumb/complex ops |
| BPU & Prefetch | Compact TAGE (hist 4/12/36/96) · 8×16B target-priority prefetch buffer |
| OoO Backend | 64-entry ROB · 4 depth-6 issue queues · **up to 6-issue / 4-retire** (`4.00 IPC` peak) |

[Optional 4-entry store buffer and out-of-order loads · 4 MSHR](../../../verification/legv7max/LSU.md) · `OOO_RAM=1`

## Measured IPC & QEMU Lockstep (XSIM + QEMU Cortex-A9)

All 27 suites (**4,272 / 4,272 instructions**) matched QEMU zero-diff ([results.json](../../../verification/legv7max/results.json)):

| Benchmark | Insts | Cycles | Measured IPC | Max Retire | Max Issue |
| :--- | ---: | ---: | ---: | ---: | ---: |
| `peak` | 1088 | 275 | **3.96** (win 4.00) | 4 | 4 |
| `chain` | 256 | 258 | **0.99** | 1 | 1 |
| `ports` | 146 | 85 | **1.72** | 4 | 6 |
| `fanout` | 226 | 134 | **1.69** | 2 | 5 |
| `pattern` | 529 | 309 | **1.71** | 2 | 3 |
| `branch` | 385 | 199 | **1.93** | 2 | 2 |
| `memory` | 122 | 219 | **0.56** | 2 | 2 |
| `multiply` | 130 | 131 | **0.99** | 2 | 3 |
| `thumb` | 101 | 126 | **0.80** | 2 | 3 |
| `fill` | 194 | 388 | **0.50** | 1 | 1 |
| `page` | 5 | 7 | **0.71** | 1 | 3 |
| `line` | 5 | 9 | **0.56** | 1 | 3 |
| `slot4` | 5 | 8 | **0.62** | 2 | 3 |
| `mixed` | 9 | 14 | **0.64** | 2 | 3 |
| `switch` | 10 | 14 | **0.71** | 2 | 2 |
| `c_arm` | 458 | 336 | **1.36** | 2 | 3 |
| `c_thumb` | 458 | 457 | **1.00** | 2 | 3 |
| `patch` | 8 | 19 | **0.42** | 1 | 2 |
| `v7_order` | 5 | 15 | **0.33** | 1 | 0 |
| `v7_pair` | 9 | 35 | **0.26** | 2 | 2 |
| `v7_stack` | 14 | 56 | **0.25** | 1 | 1 |
| `v7_excl` | 11 | 17 | **0.65** | 2 | 2 |
| `v7_mac` | 9 | 21 | **0.43** | 2 | 2 |
| `v7_it` | 11 | 24 | **0.46** | 2 | 2 |
| `v7_ext` | 11 | 12 | **0.92** | 2 | 2 |
| `v7_dsp` | 16 | 26 | **0.62** | 2 | 2 |
| `vfp` | 51 | 107 | **0.48** | 1 | 1 |
| **27-Suite Total** | **4272** | **3301** | **1.29** | — | — |
