# Radix-Max0Plus · Legv7Max

[中](./RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max0_plus_core.sv)

COMPACT 在浮点运算前增加一拍输入寄存。面积与时序数据取自改动前。

## 微架构定位

面向高能效面积优先的 **Legv7Max** 单发射顺序核：复用 `radix_max0_perf_core` 并通过 `COMPACT=1, ENABLE_DUAL_ISSUE=0` 编译期关闭第二译码与第二整数执行槽。

| 参数 | 配置 |
| :--- | :--- |
| 架构配置 | `Legv7Max`（A32 + T16/T32 Thumb-2 + VFPv3-D16 + VMSAv7 MMU） |
| 发射 / 退休宽度 | 1 宽顺序发射与退休（峰值 `1.00 IPC`） |
| TLB / L1 D$ | 4 项统一 TLB · 16 字写通式 L1 D$（支持 `LegSCU` 侦听） |
| 综合状态 | XC7Z020 OOC · 38,210 LUT · 5,026 FF · 100 MHz 约束未收敛 |

## 实测 IPC 与 QEMU 锁步（Vivado XSIM + QEMU Cortex-A9）

全部 27 组、**4,272 / 4,272 条指令**逐条比对零差异通过（完整数据见 [results.json](../../../verification/legv7max/results.json)）：

| 基准用例 | 指令数 | 周期数 | 实测 IPC | 最高退休宽 | 最高同拍发射 |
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
| `fill` | 194 | 194 | **1.00** | 1 | 1 |
| `page` | 5 | 5 | **1.00** | 1 | 1 |
| `line` | 5 | 5 | **1.00** | 1 | 1 |
| `slot4` | 5 | 5 | **1.00** | 1 | 1 |
| `mixed` | 9 | 9 | **1.00** | 1 | 1 |
| `switch` | 10 | 10 | **1.00** | 1 | 1 |
| `c_arm` | 458 | 458 | **1.00** | 1 | 1 |
| `c_thumb` | 458 | 458 | **1.00** | 1 | 1 |
| `patch` | 8 | 8 | **1.00** | 1 | 1 |
| `v7_order` | 5 | 5 | **1.00** | 1 | 1 |
| `v7_pair` | 9 | 21 | **0.43** | 1 | 1 |
| `v7_stack` | 14 | 23 | **0.61** | 1 | 1 |
| `v7_excl` | 11 | 11 | **1.00** | 1 | 1 |
| `v7_mac` | 9 | 9 | **1.00** | 1 | 1 |
| `v7_it` | 11 | 11 | **1.00** | 1 | 1 |
| `v7_ext` | 11 | 11 | **1.00** | 1 | 1 |
| `v7_dsp` | 16 | 16 | **1.00** | 1 | 1 |
| `vfp` | 51 | 75 | **0.68** | 1 | 1 |
| **27 组综合** | **4272** | **4317** | **0.99** | — | — |
