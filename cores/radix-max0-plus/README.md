# Leg Radix-Max0Plus · Legv7Max

[EN](./docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [ZH](./docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [JA](./docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](rtl/radix_max0_plus_core.sv)

Compact single-issue in-order Legv7Max core. Retains A32, Thumb, MMU, and VFP while removing the second decode slot and second integer ALU. Reduces TLB from 8 to 4 entries and data cache from 64 to 16 words, with registered FP inputs. Pre-FP-pipeline [XC7Z020 OOC synthesis](../../verification/legv7max/) uses 38,210 LUTs and 5,026 FFs (100 MHz constraint not met).

[XSIM + QEMU](../../verification/legv7max/) · 54,156/54,156 · 1.00 IPC
