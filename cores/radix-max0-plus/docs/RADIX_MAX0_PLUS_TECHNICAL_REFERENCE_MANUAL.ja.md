# Radix-Max0Plus · Legv7Max

[中](./RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max0_plus_core.sv)

A32、Thumb、MMU、VFP を維持した単発行コア。第 2 デコード系と第 2 整数 ALU を省き、TLB は 8 から 4 項目、データキャッシュは 64 から 16 ワードに削減。面積は未測定。

## シミュレーション

- QEMU Cortex-A9 · 3,034/3,034
- 独立整数加算 · 1,024 / 1024 = **1.00 IPC**
- [`make lockstep`](../../../verification/legv7max/README.md) · [JSON](../../../verification/legv7max/results.json)
