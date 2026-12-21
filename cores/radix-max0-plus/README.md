# Leg Radix-Max0Plus · Legv7Max

[中](./docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](rtl/radix_max0_plus_core.sv)

面向小型顺序核。保留 A32、Thumb、MMU 和 VFP，去掉第二译码槽与第二整数 ALU。TLB 从 8 项缩至 4 项，数据缓存从 64 个字缩至 16 个字。浮点运算输入寄存一拍。改动前的 [XC7Z020 独立综合](../../verification/legv7max/)使用 38,210 LUT、5,026 FF，100 MHz 约束未收敛。

[XSIM + QEMU](../../verification/legv7max/) · 54,156/54,156 · 1.00 IPC
