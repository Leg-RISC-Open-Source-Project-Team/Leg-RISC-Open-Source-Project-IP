# Radix-Max9Performance · Legv7Max

[中](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max9_performance_core.sv)

## 微架构规格

参考精简乱序路线构建的 **Legv7Max** 双宽乱序性能核，复用 `cores/radix-max9/rtl/max9_core.sv`（`PERFORMANCE=1, ULTRA=0`）：

| 参数 | 配置 |
| :--- | :--- |
| 架构配置 | `Legv7Max`（A32 + T16/T32 Thumb-2 + VFPv3-D16 + VMSAv7 MMU） |
| 前端与预测 | 双宽解码 · 紧凑 TAGE（128 项基础表 + 4 × 128 标签表，历史 4/12/36/96 位）· 8 × 16B 预取缓冲 |
| 乱序后端 | 16 项 ROB · 4 组深度为 6 的发射队列（整数 × 2、分支 × 1、乘/浮点 × 1） |
| 访存与退休 | 队首顺序访存 · 最高同拍 4 发射 / 2 宽退休（独立加法峰值 `2.00 IPC`） |

## 实测 IPC 与 QEMU 锁步（Vivado XSIM + QEMU Cortex-A9）

全部 10 组、**3,034 / 3,034 条指令**逐条比对零差异通过（完整数据见 [results.json](../../../verification/legv7max/results.json)）：

| 基准用例 | 指令数 | 周期数 | 实测 IPC | 最高退休宽 | 最高同拍发射 |
| :--- | ---: | ---: | ---: | ---: | ---: |
| `peak` | 1088 | 547 | **1.99** (窗口 2.00) | 2 | 3 |
| `chain` | 256 | 258 | **0.99** | 1 | 1 |
| `ports` | 146 | 102 | **1.43** | 2 | 4 |
| `fanout` | 226 | 165 | **1.37** | 2 | 4 |
| `pattern` | 529 | 309 | **1.71** | 2 | 3 |
| `branch` | 385 | 199 | **1.93** | 2 | 2 |
| `memory` | 122 | 219 | **0.56** | 2 | 2 |
| `multiply` | 130 | 131 | **0.99** | 2 | 2 |
| `thumb` | 101 | 126 | **0.80** | 2 | 3 |
| `vfp` | 51 | 107 | **0.48** | 1 | 2 |
| **10 组综合** | **3034** | **2163** | **1.40** | — | — |
