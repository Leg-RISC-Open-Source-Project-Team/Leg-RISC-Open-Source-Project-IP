# Radix-Max0Plus · Legv7Max

[中](./RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max0_plus_core.sv)

## Microarchitecture

Compact single-issue in-order **Legv7Max** core built from `radix_max0_perf_core` with `COMPACT=1, ENABLE_DUAL_ISSUE=0`.

| Parameter | Value |
| :--- | :--- |
| Profile | `Legv7Max` (A32 + T16/T32 Thumb-2 + VFPv3-D16 + VMSAv7 MMU) |
| Issue / Retire Width | 1-wide in-order (`1.00 IPC` peak) |
| TLB / L1 D$ | 4-entry unified TLB · 16-word write-through L1 D$ (`LegSCU` snoopable) |

## Measured IPC & QEMU Lockstep (XSIM + QEMU Cortex-A9)

All 19 suites (**4,186 / 4,186 instructions**) matched QEMU zero-diff ([results.json](../../../verification/legv7max/results.json)):

| Benchmark | Insts | Cycles | Measured IPC | Max Retire | Max Issue |
| :--- | ---: | ---: | ---: | ---: | ---: |
| `peak` | 1088 | 1088 | **1.00** (win 1.00) | 1 | 1 |
| `chain` | 256 | 256 | **1.00** | 1 | 1 |
| `ports` | 146 | 146 | **1.00** | 1 | 1 |
| `fanout` | 226 | 226 | **1.00** | 1 | 1 |
| `pattern` | 529 | 529 | **1.00** | 1 | 1 |
| `branch` | 385 | 385 | **1.00** | 1 | 1 |
| `memory` | 122 | 122 | **1.00** | 1 | 1 |
| `multiply` | 130 | 130 | **1.00** | 1 | 1 |
| `thumb` | 101 | 101 | **1.00** | 1 | 1 |
| `fill` | 194 | 194 | **1.00** | 1 | 1 |
| `page` | 5 | 5 | **1.00** | 1 | 1 |
| `line` | 5 | 5 | **1.00** | 1 | 1 |
| `slot4` | 5 | 5 | **1.00** | 1 | 1 |
| `mixed` | 9 | 9 | **1.00** | 1 | 1 |
| `switch` | 10 | 10 | **1.00** | 1 | 1 |
| `c_arm` | 458 | 458 | **1.00** | 1 | 1 |
| `c_thumb` | 458 | 458 | **1.00** | 1 | 1 |
| `patch` | 8 | 8 | **1.00** | 1 | 1 |
| `vfp` | 51 | 51 | **1.00** | 1 | 1 |
| **19-Suite Total** | **4186** | **4186** | **1.00** | — | — |

[XC7Z020 OOC](../../../verification/legv7max/) · 38,210 LUT · 5,026 FF · WNS −158.639 ns @ 100 MHz
