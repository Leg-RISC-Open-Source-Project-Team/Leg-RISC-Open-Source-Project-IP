# Radix-Max9Performance · Legv7Max

[中](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max9_performance_core.sv)

## 微架构规格

参考精简乱序路线构建的 **Legv7Max** 双宽乱序性能核，复用 `cores/radix-max9/rtl/max9_core.sv`（`PERFORMANCE=1, ULTRA=0`）：

| 参数 | 配置 |
| :--- | :--- |
| 架构配置 | `Legv7Max`（A32 + T16/T32 Thumb-2 + VFPv3-D16 + VMSAv7 MMU） |
| 前端与预测 | 双宽解码 · 紧凑 TAGE（128 项基础表 + 4 × 128 标签表，历史 4/12/36/96 位）· 8 × 16B 预取缓冲 |
| 乱序后端 | 32 项 ROB · 4 组深度为 6 的发射队列（整数 × 2、分支 × 1、乘/浮点 × 1） |
| 访存与退休 | 默认队首访存 · 实测同拍 4 发射 / 2 宽退休（独立加法峰值 `2.00 IPC`） |

[可选 4 项写缓冲与乱序读 · 2 MSHR](../../../verification/legv7max/LSU.md) · `OOO_RAM=1`

## 实测 IPC 与 QEMU 锁步（Vivado XSIM + QEMU Cortex-A9）

全部 27 组、**4,272 / 4,272 条指令**逐条比对零差异通过（完整数据见 [results.json](../../../verification/legv7max/results.json)）：

| 基准用例 | 指令数 | 周期数 | 实测 IPC | 最高退休宽 | 最高同拍发射 |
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
| `fill` | 194 | 388 | **0.50** | 1 | 1 |
| `page` | 5 | 8 | **0.62** | 2 | 3 |
| `line` | 5 | 9 | **0.56** | 1 | 3 |
| `slot4` | 5 | 8 | **0.62** | 2 | 3 |
| `mixed` | 9 | 14 | **0.64** | 2 | 3 |
| `switch` | 10 | 14 | **0.71** | 2 | 2 |
| `c_arm` | 458 | 336 | **1.36** | 2 | 3 |
| `c_thumb` | 458 | 457 | **1.00** | 2 | 3 |
| `patch` | 8 | 19 | **0.42** | 1 | 2 |
| `v7_order` | 5 | 15 | **0.33** | 1 | 0 |
| `v7_pair` | 9 | 35 | **0.26** | 2 | 2 |
| `v7_stack` | 14 | 56 | **0.25** | 1 | 1 |
| `v7_excl` | 11 | 17 | **0.65** | 2 | 2 |
| `v7_mac` | 9 | 21 | **0.43** | 2 | 2 |
| `v7_it` | 11 | 24 | **0.46** | 2 | 2 |
| `v7_ext` | 11 | 12 | **0.92** | 2 | 2 |
| `v7_dsp` | 16 | 26 | **0.62** | 2 | 2 |
| `vfp` | 51 | 107 | **0.48** | 1 | 1 |
| **27 组综合** | **4272** | **3622** | **1.18** | — | — |
