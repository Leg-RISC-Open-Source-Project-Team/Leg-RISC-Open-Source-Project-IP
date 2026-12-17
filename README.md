<div align="center">

<img src="./assets/leg-risc-logo.jpg" width="180" alt="Leg RISC Logo" />

# Leg RISC — 处理器与多核互联 IP 核

一套从零编写的开源 SystemVerilog 处理器核与多核互联 IP，兼容已过专利期的 ARMv6 / ARMv7。  
直接用标准 `arm-none-eabi-gcc` 编译，已在 Zynq-7020 上实板跑通原版 FreeRTOS 和 Linux。

**简体中文** · [English](./README.en.md) · [日本語](./README.ja.md) · [工作组首页](https://github.com/Leg-RISC-Open-Source-Project-Team) · [ISA 仓库](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA)

[![CI](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP/actions/workflows/ci.yml/badge.svg)](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP/actions/workflows/ci.yml)

</div>

> 独立声明：本项目与 Arm Limited 无关；处理器统一命名为 Leg Radix，仅实现已到期专利特性，采用 Apache-2.0 协议开源。

### Quick Start

```bash
git clone https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP.git
cd Leg-RISC-Open-Source-Project-IP
make sim
```

---

## 已开源 IP

### 处理器核（由低到高）

| 代号 | 架构定位 | 核心特点 | 验证状态 | 技术手册 |
| :--- | :--- | :--- | :--- | :--- |
| [**Radix-Embedded0**](./cores/radix-embedded0/) | v6-M (M0) | 3 级极简管线 + 32-IRQ | Zynq-7020 实板通过（18% LUT，FreeRTOS） | [中](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Embedded0Plus**](./cores/radix-embedded0plus/) | v6-M (M0+) | 2 级管线 + 1 拍快口 + MPU | Zynq-7020 实板通过（21% LUT，双核 1.65 IPC） | [中](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Embedded3**](./cores/radix-embedded3/) | v7-M (M3) | 3 级哈佛 + 硬件除法 + BASEPRI | Zynq-7020 单/四核实板通过（FreeRTOS） | [中](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-RT4**](./cores/radix-rt4/) | v7-R (R4) | 顺序双发 + TCM + 8 区 MPU + FIQ | Zynq-7020 实板通过（CoreMark 3.92） | [中](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max0**](./cores/radix-max0/) | v6 SMP (MPCore) | 1–4 核一致 SMP + MMU + VFP | Zynq-7020 实板通过（4 核 OS 2.96 IPC） | [中](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max0Performance**](./cores/radix-max0-performance/) | v7-A (A7 级) | 受限双译 + 部分双发 + MMU | 仿真通过（A7 锁步 100%，双核 1.84 IPC） | [中](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max9**](./cores/radix-max9/) | v7-A (A9 级) | 乱序双发 + MMU + VFPv3 | Zynq-7020 实板通过（1.92 IPC，Linux VMM） | [中](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.ja.md) |

### 多核互联

| 代号 | 定位 | 核心特点 | 验证状态 | 技术手册 |
| :--- | :--- | :--- | :--- | :--- |
| [**LegFabric-MC**](./cores/leg-fabric-mc/) | 2–8 核共享互联 | 4 体交织 SRAM + 原子锁 + IPI | Zynq-7020 4 核 E3 实板通过（92% LUT） | [中](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**LegSCU**](./cores/leg-scu/) | 1–8 核一致性 SCU | 1 拍 D$ 侦听失效 + 全局独占监控 | 仿真通过（4 核 4,540 次侦听） | [中](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Leg-SoC-RT4-E3**](./cores/leg-soc-rt4-e3/) | 异构 AMP SoC | RT4 + E3 + 双向门铃 + 写抢占锁 | 仿真通过（32 帧 CRC，5 拍 FIQ） | [README](./cores/leg-soc-rt4-e3/README.md) |
| [**Leg-SoC-bigLITTLE**](./cores/leg-soc-biglittle/) | 1+1 透明大小核 | LegSCU + RV 风格调度 + Linux DTS | 仿真通过（热迁移 1.83x 加速） | [README](./cores/leg-soc-biglittle/README.md) |

---

## 怎么逛仓库

- **跑仿真或综合**：每个 `cores/<ip>/` 目录都自带 `rtl/`、`tb/`、`fpga/` 与 FuseSoC `.core` 文件，直接进对应子目录即可。
- **看实板报告**：Zynq-7020 JTAG 实板签核日志放在各核的 `fpga/mizar_z7/` 目录下。
- **看版本变更**：完整 `Leg2026-x` 发布历史见 [`CHANGELOG.md`](./CHANGELOG.md)。
- **查指令集与专利表**：见上游 [ISA 仓库](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA)。
