# Radix-Max9Performance · Legv7Max

[中](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max9_performance_core.sv)

## マイクロアーキテクチャ

2 ワイド・アウトオブオーダー **Legv7Max** コア（16 エントリ ROB、深さ 6 の 4 発行キュー、コンパクト TAGE、8×16B プリフェッチバッファ）。

## 実測 IPC と QEMU ロックステップ（3,034/3,034 一致）

| ベンチマーク | 命令数 | サイクル | 実測 IPC | 最大リタイア幅 | 最大同時発行 |
| :--- | ---: | ---: | ---: | ---: | ---: |
| `peak` | 1088 | 547 | **1.99** (win 2.00) | 2 | 3 |
| `chain` | 256 | 258 | **0.99** | 1 | 1 |
| `ports` | 146 | 102 | **1.43** | 2 | 4 |
| `fanout` | 226 | 165 | **1.37** | 2 | 4 |
| `pattern` | 529 | 309 | **1.71** | 2 | 3 |
| `branch` | 385 | 199 | **1.93** | 2 | 2 |
| `memory` | 122 | 219 | **0.56** | 2 | 2 |
| `multiply` | 130 | 131 | **0.99** | 2 | 2 |
| `thumb` | 101 | 126 | **0.80** | 2 | 3 |
| `vfp` | 51 | 107 | **0.48** | 1 | 2 |
| **10 テスト合計** | **3034** | **2163** | **1.40** | — | — |
