# Radix-Max9Ultra · Legv7Max

[中](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max9_ultra_core.sv)

ROB は 16 項目。整数 2 系統、分岐、乗算・浮動小数点に各 6 項目の発行キューを使用。メモリ操作は ROB 先頭から発行。

128 ビットフェッチ。追加 2 枠は条件なしの対応 A32 整数命令用。Thumb、ページ境界、従来の命令キャッシュ使用時は 2 幅。第 4 整数枠と分岐は発行資源を共有。最大 6 発行、4 リタイア。

TAGE 履歴は 4、12、36、96 ビット。予測先を優先し最大 4 ライン先読み。副作用のない 16 バイト命令読み出しでのみ `pf_ready` を返します。

## シミュレーション

- QEMU Cortex-A9 · 3,034/3,034
- 独立整数加算 · 1,024 / 256 = **4.00 IPC**
- [`make lockstep`](../../../verification/legv7max/README.md) · [JSON](../../../verification/legv7max/results.json)
