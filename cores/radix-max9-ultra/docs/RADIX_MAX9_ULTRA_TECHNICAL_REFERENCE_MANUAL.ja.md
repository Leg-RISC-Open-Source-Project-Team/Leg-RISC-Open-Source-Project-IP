# Radix-Max9Ultra · Legv7Max

[中](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max9_ultra_core.sv)

## マイクロアーキテクチャ

128 ビット 4 ワイドデコード・最大 6 発行・4 リタイアの **Legv7Max** フラグシップ OoO コア（16 エントリ ROB、コンパクト TAGE、8×16B プリフェッチバッファ）。

## 実測 IPC と QEMU ロックステップ（3,034/3,034 一致）

| ベンチマーク | 命令数 | サイクル | 実測 IPC | 最大リタイア幅 | 最大同時発行 |
| :--- | ---: | ---: | ---: | ---: | ---: |
| `peak` | 1088 | 275 | **3.96** (win 4.00) | 4 | 4 |
| `chain` | 256 | 258 | **0.99** | 1 | 1 |
| `ports` | 146 | 85 | **1.72** | 4 | 6 |
| `fanout` | 226 | 134 | **1.69** | 2 | 5 |
| `pattern` | 529 | 309 | **1.71** | 2 | 3 |
| `branch` | 385 | 199 | **1.93** | 2 | 2 |
| `memory` | 122 | 219 | **0.56** | 2 | 2 |
| `multiply` | 130 | 131 | **0.99** | 2 | 2 |
| `thumb` | 101 | 126 | **0.80** | 2 | 3 |
| `vfp` | 51 | 107 | **0.48** | 1 | 2 |
| **10 テスト合計** | **3034** | **1843** | **1.65** | — | — |
