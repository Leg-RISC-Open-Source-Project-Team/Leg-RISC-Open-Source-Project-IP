# `Radix-RT4` — Clean-Room `Legv7Realtime` 2-Wide Superscalar Hard Real-Time IP Core

**简体中文** · [**完整技术参考手册 (TRM)**](./docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md) · [**English TRM**](./docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.en.md) · [**日本語 TRM**](./docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.ja.md)

[![Core](https://img.shields.io/badge/Core-Radix--RT4-0F172A)](./rtl/radix_rt4_core.sv)
[![Release](https://img.shields.io/badge/Release-Leg2026--8-2563EB)](../../CHANGELOG.md)
[![Profile](https://img.shields.io/badge/ISA-Legv7Realtime_(A32%2FT32_Interworking)-16A34A)](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA)
[![CoreMark](https://img.shields.io/badge/CoreMark-3.92_CM%2FMHz_(A32)_%7C_3.74_CM%2FMHz_(T32)-059669)](#快速仿真上手)
[![License](https://img.shields.io/badge/License-Apache--2.0-7C3AED)](../../LICENSE)

---

## 核心摘要

**`Radix-RT4`** 是 **Leg RISC Open Source Project** **`Leg Radix`** 处理器家族中面向工业实时控制、汽车/飞控确定性计算、基带处理与存储控制器场景的 **32 位顺序双发射超标量硬实时处理器 IP 核**：

- **双指令集无缝互通（A32 + T16/T32 Interworking）**：支持 `BX`/`BLX`、`POP {..., pc}`、`LDR pc` 与 `SRS`/`RFE` 跨指令集状态切换（`CPSR.T` 动态翻转），包含硬件 `SDIV`/`UDIV`、饱和算术 DSP（`QADD`/`QSUB`/`QDADD`/`QDSUB`）与半字/长乘累加（`SMULxy`/`SMLAxy`/`SMLAL`）；
- **顺序双发射超标量微架构**：64-bit 单拍双字 `ITCM` 取指 + 双路并行译码 + 零等待 `DTCM`（含写后紧邻读四字节前递旁路），支持 `ALU+ALU`、`DTCM Load+ALU`、`ALU+Branch` 同拍双发射（理论峰值 **`2.000 IPC`**，实板算子核 **`1.602 IPC`**，官方 CoreMark 实测 **`3.9183 CoreMark/MHz (A32)` / `3.7447 CoreMark/MHz (T32)`**）；
- **硬实时异常与 8 区 `PMSAv7` MPU**：7 特权模式完整分组寄存器堆（含独立 `FIQ` 私有 `R8_fiq–R14_fiq`，`10,511` 次连续采样 `FIQ` 向量发射延迟 **`1~10` 拍、平均 `2.43` 拍**）+ CP15 8 区域硬件内存保护单元（支持高编号优先级覆盖、`SRD` 8 子区掩码、`XN` 禁执行 Prefetch Abort `IFSR`/`IFAR` 与精确 Data Abort `DFSR`/`DFAR`）。

---

## 目录结构

| 目录 / 文件 | 说明 |
| :--- | :--- |
| [`docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md`](./docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md) | **《Radix-RT4 处理器技术参考手册与集成指南》**（双发射配对规则、7 模式寄存器组、CP15 8 区 MPU 寄存器表、`ITCM`/`DTCM` 时序及 FreeRTOS `ARM_CRx` 移植指南） |
| [`rtl/radix_rt4_core.sv`](./rtl/radix_rt4_core.sv) · [`rtl/rt4_core.sv`](./rtl/rt4_core.sv) | `Radix-RT4` 顶层核心模块（100% 厂商中立 SystemVerilog-2012） |
| [`rtl/legv7_a32_decoder.sv`](./rtl/legv7_a32_decoder.sv) · [`rtl/legv7_t32_decoder.sv`](./rtl/legv7_t32_decoder.sv) | 双路并行 `A32` / `T16`+`T32` 净室译码器（含 `PATENT_EPOCH` 静态门控） |
| [`rtl/rt4_soc.sv`](./rtl/rt4_soc.sv) | 厂商中立单周期 `ITCM`/`DTCM` 参考 SoC 封装与硬件周期级超标量 IPC 测量窗口 |
| [`tb/tb_rt4.sv`](./tb/tb_rt4.sv) · [`tb/tb_rt4_accept.sv`](./tb/tb_rt4_accept.sv) | 裸机超标量 + MPU 自检测试台（`0xA704CAFE`）与四关硬实时深度验收测试台 |
| [`sw/baremetal/`](./sw/baremetal/) · [`sw/acceptance_gates/`](./sw/acceptance_gates/) | 裸机基准汇编与 Gate 1（7 模式嵌套 FIQ）、Gate 2（8 区 MPU）、Gate 4（FIQ WCET）验收源码 |
| [`leg_radix_rt4.core`](./leg_radix_rt4.core) · [`RELEASE_MANIFEST.json`](./RELEASE_MANIFEST.json) | FuseSoC `CAPI=2` 核心描述文件与四关验收溯源清单 |

---

## 快速仿真上手

```bash
# 使用 Vivado XSIM 或 Verilator 运行 Radix-RT4 双发射 + FIQ + 8 区 MPU 自检测试 (期望输出 0xA704CAFE, Kernel IPC = 1.602)
xvlog --sv -f tb/filelist.f && xelab tb_rt4 -s sim_rt4 && xsim sim_rt4 -R -onfinish quit
```
