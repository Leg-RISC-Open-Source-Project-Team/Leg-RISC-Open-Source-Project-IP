# Radix-Max9Performance · Legv7Max

[中](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max9_performance_core.sv)

## マイクロアーキテクチャ

2 ワイド・アウトオブオーダー **Legv7Max** コア（32 エントリ ROB、深さ 6 の 4 発行キュー、コンパクト TAGE、8×16B プリフェッチバッファ）。

[オプションの 4 エントリストアバッファと順序外ロード · 2 MSHR](../../../verification/legv7max/LSU.md) · `OOO_RAM=1`

## 実測 IPC と QEMU ロックステップ（4,186/4,186 一致）

| ベンチマーク | 命令数 | サイクル | 実測 IPC | 最大リタイア幅 | 最大同時発行 |
| :--- | ---: | ---: | ---: | ---: | ---: |
| `peak` | 1088 | 547 | **1.99** (win 2.00) | 2 | 3 |
| `chain` | 256 | 258 | **0.99** | 1 | 1 |
| `ports` | 146 | 102 | **1.43** | 2 | 4 |
| `fanout` | 226 | 165 | **1.37** | 2 | 4 |
| `pattern` | 529 | 309 | **1.71** | 2 | 3 |
| `branch` | 385 | 199 | **1.93** | 2 | 2 |
| `memory` | 122 | 219 | **0.56** | 2 | 2 |
| `multiply` | 130 | 131 | **0.99** | 2 | 3 |
| `thumb` | 101 | 126 | **0.80** | 2 | 3 |
| `fill` | 194 | 388 | **0.50** | 1 | 2 |
| `page` | 5 | 8 | **0.62** | 2 | 3 |
| `line` | 5 | 9 | **0.56** | 1 | 3 |
| `slot4` | 5 | 8 | **0.62** | 2 | 3 |
| `mixed` | 9 | 12 | **0.75** | 2 | 3 |
| `switch` | 10 | 14 | **0.71** | 2 | 2 |
| `c_arm` | 458 | 336 | **1.36** | 2 | 3 |
| `c_thumb` | 458 | 457 | **1.00** | 2 | 3 |
| `patch` | 8 | 19 | **0.42** | 1 | 2 |
| `vfp` | 51 | 107 | **0.48** | 1 | 2 |
| **19 テスト合計** | **4186** | **3414** | **1.23** | — | — |
