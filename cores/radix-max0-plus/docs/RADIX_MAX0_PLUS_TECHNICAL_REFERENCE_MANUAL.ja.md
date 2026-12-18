# Radix-Max0Plus · Legv7Max

[中](./RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max0_plus_core.sv)

## マイクロアーキテクチャ

面積効率重視の **Legv7Max** 単発行順序実行コア（`radix_max0_perf_core` の `COMPACT=1, ENABLE_DUAL_ISSUE=0` 構成）。4 エントリ TLB、16 ワード L1 D$、VFPv3-D16、VMSAv7 MMU を備えます。

## 実測 IPC と QEMU ロックステップ（3,034/3,034 一致）

| ベンチマーク | 命令数 | サイクル | 実測 IPC | 最大リタイア幅 | 最大同時発行 |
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
| **10 テスト合計** | **3034** | **3034** | **1.00** | — | — |
