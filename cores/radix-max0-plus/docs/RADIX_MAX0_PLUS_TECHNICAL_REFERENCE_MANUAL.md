# Radix-Max0Plus · Legv7Max

[中](./RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max0_plus_core.sv)

面向小型顺序核。保留 A32、Thumb、MMU 和 VFP，去掉第二译码槽与第二整数 ALU。TLB 从 8 项缩至 4 项，数据缓存从 64 个字缩至 16 个字。尚未综合测量面积。

## 仿真结果

- QEMU Cortex-A9 · 3,034/3,034
- 独立整数加法 · 1,024 / 1024 = **1.00 IPC**
- [`make lockstep`](../../../verification/legv7max/README.md) · [JSON](../../../verification/legv7max/results.json)
