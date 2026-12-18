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

All 10 suites (**3,034 / 3,034 instructions**) matched QEMU zero-diff ([results.json](../../../verification/legv7max/results.json)):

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
| `vfp` | 51 | 51 | **1.00** | 1 | 1 |
| **10-Suite Total** | **3034** | **3034** | **1.00** | — | — |
