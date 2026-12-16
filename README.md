<div align="center">

<img src="./assets/leg-risc-logo.jpg" width="200" alt="Leg RISC Open Source Project Logo" />

# Leg RISC Open Source Project — Leg Radix Processor & Interconnect IP Cores

### 原生净室（Clean-Room）多核互联、Leg v7 / Leg v6 全系处理器 IP 核与 SoC 验证平台
*Vendor-Neutral SystemVerilog-2012 Processor & Multi-Core Interconnect IP Portfolio*

**简体中文** · [**English**](./README.en.md) · [**日本語**](./README.ja.md)

[![Working Group](https://img.shields.io/badge/Org-Leg--RISC--Open--Source--Project--Team-0F172A)](https://github.com/Leg-RISC-Open-Source-Project-Team)
[![Release](https://img.shields.io/badge/Release-Leg2026--10-2563EB)](./CHANGELOG.md)
[![LegFabric-MC](https://img.shields.io/badge/LegFabric--MC-2..8_Core_Interconnect-0284C7)](./cores/leg-fabric-mc/)
[![Leg v7 Cores](https://img.shields.io/badge/Leg_v7-Embedded3_%7C_RT4_%7C_Max9-059669)](./cores/radix-max9/)
[![Leg v6 Cores](https://img.shields.io/badge/Leg_v6_(v7--Compat)-Embedded0_%7C_Embedded0Plus_%7C_Radix--Max0-16A34A)](./cores/radix-max0/)
[![License](https://img.shields.io/badge/License-Apache--2.0-7C3AED)](./LICENSE)

[**工作组首页**](https://github.com/Leg-RISC-Open-Source-Project-Team) · [**`LegFabric-MC`**](./cores/leg-fabric-mc/) · [**`Radix-Embedded0` (M0)**](./cores/radix-embedded0/) · [**`Radix-Embedded0Plus` (M0+)**](./cores/radix-embedded0plus/) · [**`Radix-Embedded3`**](./cores/radix-embedded3/) · [**`Radix-RT4`**](./cores/radix-rt4/) · [**`Radix-Max9`**](./cores/radix-max9/) · [**`Radix-Max0`**](./cores/radix-max0/) · [**上游 ISA 仓库**](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA)

</div>

---

## 仓库定位

本仓库是 **Leg RISC Open Source Project** 工作组下属的**原生净室处理器核与多核互联硬件 IP 专仓**，与上游指令集规范仓库 [**`Leg-RISC-Open-Source-Project-ISA`**](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA) 解耦维护：

- **100% 原生净室微架构**：内部统一采用无 RV32 依赖的定长微操作 `leg_uop_t`；由于 `Leg v7` 天然向下兼容 `v6` / `v6K` / `v6-M`，本仓库同时提供 `Leg v7` 全系列核心（`Radix-Embedded3` / `Radix-RT4` / `Radix-Max9`）以及基于 `Leg v7` 向下兼容超集底座构建的 **`Leg v6` 系列核心（`Radix-Embedded0` M0、`Radix-Embedded0Plus` M0+ 单/双核、`Radix-Max0` 1–4 核硬件缓存一致 SMP 集群）**；
- **原生净室多核互联 `LegFabric-MC`**：支持 2~8 核零等待并行取指、4 体轮转交织纯 LUTRAM 共享一致性 SRAM、全局 `LDREX`/`STREX` 独占监视器、32 路硬件原子自旋锁与 IPI 核间门铃矩阵；
- **100% 厂商中立 SystemVerilog-2012**：全部 7 大 IP 模块均附带自检测试台、FuseSoC `.core` 描述文件与中/英/日三语技术参考手册（TRM）。

---

## 全系已开源发布 IP 核与技术参考手册总览（`Leg2026-10`）

```mermaid
flowchart TD
    ISA["上游规范：Leg-RISC-Open-Source-Project-ISA<br/>(Leg v7 & 向下兼容 Leg v6 · PATENT_EPOCH = 2026)"]
    ISA --> FAB["LegFabric-MC (2..8 核共享一致性互联)<br/>4 体交织 SRAM · 全局 LDREX/STREX · 32 自旋锁 · IPI"]
    ISA --> V7["Leg v7 原生净室核心家族"]
    ISA --> V6["Leg v6 家族 (基于 Leg v7 向下兼容底座设计)"]
    V7 --> E3["Radix-Embedded3<br/>Legv7Embedded · 单核 FreeRTOS & 2/3/4 核 SMP"]
    V7 --> R4["Radix-RT4<br/>Legv7Realtime · 顺序双发射 3.92 CM/MHz"]
    V7 --> M9["Radix-Max9<br/>Legv7Max · 乱序双发射 + Zynq DDR3 Linux SoC"]
    V6 --> E0["Radix-Embedded0 (M0)<br/>3 级极简管线 · 2-bit LegVIC"]
    V6 --> E0P["Radix-Embedded0Plus (M0+)<br/>2 级零气泡管线 · VTOR · 1-Cycle IOPORT · 8 区 MPU · 双核 SoC"]
    V6 --> L11["Radix-Max0 (1..4 核一致 SMP)<br/>PERIPHBASE LegSCU 写侦听 + LegDIC SGI/PPI + MMU + VFP"]
    FAB --- E3 & E0P
```

| IP 代号 | 架构代际 / 配置 | 顶层与参考 SoC 模块 | 核心微架构与实测吞吐指标 | 技术参考手册（中 / 英 / 日） |
| :--- | :---: | :--- | :--- | :--- |
| **[`LegFabric-MC`](./cores/leg-fabric-mc/)** | 多核一致性互联 (`2..8` 核) | `leg_fabric_mc.sv` · `radix_embedded3_mc_cluster.sv` | 4 体轮转交织 SRAM + 全局 `LDREX`/`STREX` + 32 硬件自旋锁 + IPI；**E3 2/3/4 核 `1.609` / `2.445` / `3.298` 集群 IPC + Mizar Z7 4 核实板 JTAG 签核通过 (`0x4D435041`, `WNS +17.83 ns`)** | [**中文**](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.en.md) · [**JA**](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Embedded0`](./cores/radix-embedded0/)** | `Leg v6` / `Legv6Embedded` (M0) | `radix_embedded0_core.sv` · `radix_embedded0_mcu_soc.sv` | v7 兼容 3 级管线 (`CPUID=0x4C06C200`) + 2-bit `0xC0` 32-IRQ `LegVIC` + UART/GPIO/Timer；`-mcpu=cortex-m0` **`0.807 IPC` (`0xE600CAFE`)** | [**中文**](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.en.md) · [**JA**](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Embedded0Plus`](./cores/radix-embedded0plus/)** | `Leg v6` / `Legv6Embedded` (M0+) | `radix_embedded0plus_core.sv` · `radix_embedded0plus_dual_mcu_soc.sv` | **2 级零气泡管线** (`CPUID=0x4C06C601`) + SRAM `VTOR` + **1 拍 `IOPORT` 快口** + **8 区 `PMSAv6` MPU** + **RP2040 级双核 SoC (`0.977` 单核 / `1.906` 双核 IPC)** | [**中文**](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [**JA**](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Max0`](./cores/radix-max0/)** | `Leg v6` / `Legv6SMP` (`ARM11 MPCore` 级) | `radix_max0_core.sv` · `radix_max0_cluster.sv` | **1–4 核硬件缓存一致 SMP** (`PERIPHBASE=0x1F000000`：**`LegSCU` 跨核 L1 D$ 写侦听 + `LegDIC` 三维 `SGI`/`PPI #29` + 私有定时器**) + 二级 MMU + VFP；`-mcpu=mpcore` **4 核 `2.706 IPC` (`0x114CCAFE`)** | [**中文**](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.en.md) · [**JA**](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Embedded3`](./cores/radix-embedded3/)** | `Legv7Embedded` (M3 级) | `radix_embedded3_core.sv` · `embedded3_mcu_soc.sv` | 3 级哈佛零等待管线 + `SDIV`/`UDIV` + 4-bit `BASEPRI` `LegVIC`；**Mizar Z7 实板 `0.879 IPC` + 未修改 FreeRTOS V11.1.0 连续 888.69 万拍零故障 + 2~4 核 `LegFabric-MC` 就绪** | [**中文**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · [**JA**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-RT4`](./cores/radix-rt4/)** | `Legv7Realtime` (R4 级) | `radix_rt4_core.sv` · `rt4_soc.sv` | 顺序双发射 + `ITCM`/`DTCM` + 8 区 `PMSAv7` MPU + 独立 `FIQ`；**Mizar Z7 实板 `1.602 IPC` + CoreMark `3.92`/`3.74` CM/MHz + FreeRTOS `ARM_CRx` 通过** | [**中文**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.en.md) · [**JA**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Max9`](./cores/radix-max9/)** | `Legv7Max` (A9 级) | `radix_max9_core.sv` · `max9_zynq_linux_soc.sv` | 乱序双发射（Tomasulo RAT + 8 项双退休 ROB + 4 执行管线）+ 二级 `VMSAv7` MMU + `VFPv3-D16`；**Mizar Z7 实板 `1.918 IPC` + Zynq `S_AXI_HP0` DDR3 Linux VMM 通过** | [**中文**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.en.md) · [**JA**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.ja.md) |

---

## `Leg20xx-x` 提交记录

| 版本 / 提交标识 | 日期 | 说明 |
| :---: | :---: | :--- |
| **`Leg2026-10`** | 2026-12-17 | **统一 `Leg Radix` 命名体系：将 `MPCore` 级 1–4 核硬件缓存一致应用处理器正式定名为 `Radix-Max0`（`cores/radix-max0/`，`radix_max0_core.sv` / `radix_max0_cluster.sv`）并同步更新全套三语手册** |
| **`Leg2026-9`** | 2026-12-17 | **正式发布多核一致性互联 IP `LegFabric-MC`（完成 `Radix-Embedded3` 2/3/4 核集群并行验证与 Mizar Z7 `xc7z020` 4 核实板 JTAG 签核，`3.298` 集群 IPC）以及基于 `Leg v7` 向下兼容底座设计的 `Leg v6` 全家族核心：`Radix-Embedded0`（M0）、`Radix-Embedded0Plus`（M0+ 2 级零气泡管线 + `VTOR` + 1 拍 `IOPORT` + 8 区 MPU + 双核 SoC）与 `Radix-Max0`（1–4 核 `LegSCU` 硬件缓存一致 SMP + `LegDIC` + 二级 MMU + VFP）及全套三语技术参考手册** |
| **`Leg2026-8`** | 2026-12-17 | 实时架构配置标识统一更新为全称 **`Legv7Realtime`**（对应硬实时核 `Radix-RT4`） |
| **`Leg2026-7`** | 2026-12-17 | 正式开源发布 `Radix-RT4` 与 `Radix-Max9`（含 Zynq `S_AXI_HP0` DDR3 Linux SoC）及中/英/日 TRM |
| **`Leg2026-4`** | 2026-12-17 | 确立处理器核心家族统一品牌 `Leg Radix` 并升级目录与手册 |
| **`Leg2026-3`** | 2026-12-17 | 正式发布首颗微控制器 IP 核 `Radix-Embedded3`、FreeRTOS 参考 SoC 及三语 TRM |
| **`Leg2026-1`** | 2026-12-17 | 建立独立原生净室处理器 IP 核仓库 `Leg-RISC-Open-Source-Project-IP` |
