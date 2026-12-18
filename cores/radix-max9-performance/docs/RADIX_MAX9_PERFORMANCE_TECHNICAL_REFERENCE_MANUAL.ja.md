# Radix-Max9Performance · Legv7Max

[中](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max9_performance_core.sv)

ROB は 16 項目。整数 2 系統、分岐、乗算・浮動小数点に各 6 項目の発行キューを使用。メモリ操作は ROB 先頭から発行。

2 命令デコード・リタイア。分岐は専用ポートで整数演算と並行実行。

TAGE 履歴は 4、12、36、96 ビット。予測先を優先し最大 4 ライン先読み。副作用のない 16 バイト命令読み出しでのみ `pf_ready` を返します。

## シミュレーション

- QEMU Cortex-A9 · 3,034/3,034
- 独立整数加算 · 1,024 / 512 = **2.00 IPC**
- [`make lockstep`](../../../verification/legv7max/README.md) · [JSON](../../../verification/legv7max/results.json)
