<div align="center">

<img src="./assets/leg-risc-logo.jpg" width="200" alt="Leg RISC Open Source Project Logo" />

# Leg RISC Open Source Project — Leg Radix Processor IP Cores

### 原生净室（Clean-Room）Leg Radix 系列处理器 IP 核与 SoC 验证平台
*Vendor-Neutral SystemVerilog-2012 Processor IP Cores (`Radix-Embedded3` · `Radix-RT4` · `Radix-Max9`)*

**简体中文** · [**English**](./README.en.md) · [**日本語**](./README.ja.md)

[![Working Group](https://img.shields.io/badge/Org-Leg--RISC--Open--Source--Project--Team-0F172A)](https://github.com/Leg-RISC-Open-Source-Project-Team)
[![Release](https://img.shields.io/badge/Release-Leg2026--8-2563EB)](./CHANGELOG.md)
[![Radix-Embedded3](https://img.shields.io/badge/Radix--Embedded3-Released_(RTL_%2B_TRM)-059669)](./cores/radix-embedded3/)
[![Radix-RT4](https://img.shields.io/badge/Radix--RT4-Released_(RTL_%2B_TRM)-059669)](./cores/radix-rt4/)
[![Radix-Max9](https://img.shields.io/badge/Radix--Max9-Released_(RTL_%2B_Linux_SoC_%2B_TRM)-059669)](./cores/radix-max9/)
[![Upstream ISA](https://img.shields.io/badge/ISA_Spec-Leg_v7-16A34A)](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA)
[![License](https://img.shields.io/badge/License-Apache--2.0-7C3AED)](./LICENSE)

[**工作组首页**](https://github.com/Leg-RISC-Open-Source-Project-Team) · [**`Radix-Embedded3`**](./cores/radix-embedded3/) · [**`Radix-RT4`**](./cores/radix-rt4/) · [**`Radix-Max9`**](./cores/radix-max9/) · [**上游 ISA 仓库**](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA) · [**专利与商标合规政策**](./PATENT_AND_TRADEMARK_POLICY.md)

</div>

---

## 仓库定位

本仓库是 **Leg RISC Open Source Project** 工作组下属的**原生净室 `Leg Radix` 处理器硬件 IP 核专仓**，与上游指令集规范及工具链仓库 [**`Leg-RISC-Open-Source-Project-ISA`**](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA) 解耦维护：

- **100% 原生净室微架构**：内部统一采用无 RV32 依赖的定长微操作 `leg_uop_t`，所有流水线、双发射仲裁器、Tomasulo 寄存器重命名、Smith-Pleszkun ROB、MMU/MPU 与中断控制器均基于公有领域经典体系结构论文与已失效专利独立编写；
- **100% 厂商中立 RTL**：核心层纯标准 SystemVerilog-2012，零厂商硬核原语耦合，可无缝面向 **Xilinx Zynq-7000 (`xc7z020`)**、**Intel Arria 10 (`10AX115H`)** 及 ASIC 流程综合；
- **三核全员实板与 OS 验收开源**：三颗核心均已完成 **QEMU 11.1.0 黄金模型逐指令锁步 + Mizar Z7 (`xc7z020-2`) 物理硅片 JTAG 实测 + 真实操作系统（未修改 FreeRTOS V11.1.0 / Linux VMM）验收** 并随完整技术参考手册（TRM）开源发布。

---

## `Leg Radix` 已开源发布 IP 核与技术手册索引（`Leg2026-7`）

| 核心代号 | 源码目录 | 顶层核心与参考 SoC 模块 | 技术参考手册（中 / 英 / 日） |
| :--- | :--- | :--- | :--- |
| **[`Radix-Embedded3`](./cores/radix-embedded3/)** | [`cores/radix-embedded3/`](./cores/radix-embedded3/) | `radix_embedded3_core.sv` · `embedded3_mcu_soc.sv` (FreeRTOS SoC) | [**中文完整版**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · [**JA**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-RT4`](./cores/radix-rt4/)** | [`cores/radix-rt4/`](./cores/radix-rt4/) | `radix_rt4_core.sv` · `rt4_soc.sv` (`ITCM`/`DTCM` + 8 区 MPU) | [**中文完整版**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.en.md) · [**JA**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Max9`](./cores/radix-max9/)** | [`cores/radix-max9/`](./cores/radix-max9/) | `radix_max9_core.sv` · `max9_zynq_linux_soc.sv` (`S_AXI_HP0` Linux SoC) | [**中文完整版**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.en.md) · [**JA**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.ja.md) |

---

## 三颗原生净室 IP 核架构规格

```mermaid
flowchart TD
    ISA["上游规范：Leg-RISC-Open-Source-Project-ISA<br/>(PATENT_EPOCH = 2026)"] --> E3["Radix-Embedded3 (已开源发布)<br/>Legv7Embedded · 3 级哈佛 MCU 核"]
    ISA --> R4["Radix-RT4 (已开源发布)<br/>Legv7Realtime · 顺序双发射硬实时核"]
    ISA --> M9["Radix-Max9 (已开源发布)<br/>Legv7Max · 乱序双发射应用处理器核"]
```

| 指标维度 | [`Radix-Embedded3`](./cores/radix-embedded3/) | [`Radix-RT4`](./cores/radix-rt4/) | [`Radix-Max9`](./cores/radix-max9/) |
| :--- | :--- | :--- | :--- |
| **架构配置** | `Legv7Embedded`（对标 v7-M） | `Legv7Realtime`（对标 v7-R） | `Legv7Max`（对标 v7-A） |
| **前端取指与译码** | 跨字半字对齐 + 单路 `T16`/`T32` | 64-bit 取指 + 双路 `A32`/`T32` | 64-bit 取指 + 双路 `A32`/`T32` + `gshare`/BTB |
| **发射与执行管线** | 顺序单发射 + 零等待 `LDR` + 写后读前递 + 微序列器 | 顺序双发射（`ALU+ALU` / `DTCM LDR+ALU` / `ALU+分支`） | **乱序双发射**（三域 Tomasulo RAT + 8 项 ROB + 4 并发执行管道 + 双按序退休） |
| **存储与保护** | 零等待哈佛指令/数据总线 | 单周期 `ITCM`/`DTCM` + 8 区 `PMSAv7` MPU (`SRD`/`XN`) | 直映写通 L1 + 8 项 `ASID` TLB + 二级硬件 `VMSAv7` PTW (`TTBR0`/`TTBR1`) |
| **算术与浮点** | 桶形移位 ALU + 32/64b MUL + 硬件 `SDIV`/`UDIV` | 含 `SDIV`/`UDIV` + `QADD`/`SMULxy` 实时饱和 DSP | 双整数 ALU + 流水线 MUL + **32 寄存器 IEEE-754 `VFPv3-D16` (`FPEXC.EN` 惰性切换)** |
| **异常与中断** | `MSP`/`PSP` + `LegVIC`（`SysTick`/`PendSV`/高 4 位 `BASEPRI` + 8 字自动对齐压栈） | 7 特权模式 + 独立 `FIQ`（`R8_fiq–R14_fiq`，`1~10` 拍响应） | 8 特权模式（含 `SMC`、`SRS`/`RFE`、`LDM^`/`STM^`、`VBAR`、`TPIDR*` TLS） |
| **理论峰值 IPC** | **`1.000 IPC`** | **`2.000 IPC`** | **`2.000 IPC`** |
| **实板算子持续 IPC** | **`0.879 IPC`** (`225 inst / 256 cyc`) | **`1.602 IPC`** (`258 inst / 161 cyc`) | **`1.918 IPC`** (`257 inst / 134 cyc`，4KB 页表开启下) |

---

## 实板与操作系统级验收看板（Mizar Z7 `xc7z020-2`）

| IP 核 | `xc7z020-2` 资源占用（单核实测） | 布线后时序 | 物理 FPGA 实板 JTAG 验证 | 系统软件与锁步压力验收 | RTL 合入状态 |
| :---: | :--- | :---: | :---: | :--- | :---: |
| **[`Radix-Embedded3`](./cores/radix-embedded3/)** | `8,537` Logic LUT (`16.05%`) · `1,555` FF · `10` DSP | `WNS +18.53 ns` | **已通过** (`0xE303CAFE` & `0x50415353`) | **实板运行未修改版 FreeRTOS V11.1.0 超 888.69 万拍 14/14 零故障通过** (`0.724` OS IPC) + QEMU 11.1.0 NVIC 锁步 100% 一致 | **已开源发布 ([`cores/radix-embedded3`](./cores/radix-embedded3/))** |
| **[`Radix-RT4`](./cores/radix-rt4/)** | `22,002` Slice LUT (`41.36%`) · `2,819` FF · `10` DSP | `WNS +18.24 ns` | **已通过** (`0xA704CAFE`, **`1.602 IPC`**) | **四关全通过**：7 模式 `2,865` 次 `FIQ` 嵌套零串扰 · 8 区 MPU `9/9` · **官方 CoreMark `3.92`/`3.74` CM/MHz (`A32`/`T32`)** · 未修改 FreeRTOS `ARM_CRx` 混编通过 · `10,511` 次 `FIQ` 响应 `1~10` 拍 | **已开源发布 ([`cores/radix-rt4`](./cores/radix-rt4/))** |
| **[`Radix-Max9`](./cores/radix-max9/)** | `51,549` Slice LUT (`96.90%`) · `10,023` FF · `12` DSP | `WNS +18.01 ns` | **已通过** (`0xA909CAFE`, **`1.918 IPC`**) | QEMU `cortex-a9` 二级 MMU/COW 227 步零偏离通过；**Zynq `S_AXI_HP0` 64MB DDR3 Linux VMM + `/init` 用户态 + COW + 惰性 VFP 验收通过 (`0x4C4E5839`)** | **已开源发布 ([`cores/radix-max9`](./cores/radix-max9/))** |

> 下阶段扩展目标平台：**Intel Arria 10 GX 1150 (`10AX115H`)**（`427,200` ALMs / `1,518` 原生硬核 FP32 DSP，支持单芯片部署 `4×Radix-Max9 SMP + 2×Radix-RT4 + 1×Radix-Embedded3` 完整异构集群）。

---

## `Leg20xx-x` 提交记录

| 版本 / 提交标识 | 日期 | 说明 |
| :---: | :---: | :--- |
| **`Leg2026-8`** | 2026-12-17 | 同步上游架构配置全称命名：将实时架构 Profile 标识统一更新为 **`Legv7Realtime`**（对应硬实时核心 `Radix-RT4`） |
| **`Leg2026-7`** | 2026-12-17 | **正式开源发布 `Radix-RT4`（顺序双发射硬实时核）与 `Radix-Max9`（乱序双发射应用核 + Zynq `S_AXI_HP0` DDR3 Linux SoC）全套 RTL、自检测试台及中/英/日技术参考手册（TRM），`Leg Radix` 三核全员开源完成** |
| **`Leg2026-6`** | 2026-12-17 | 更新 `Radix-RT4` 四关硬实体验收全部通过（`3.9183` / `3.7447` CoreMark/MHz、未修改 FreeRTOS `ARM_CRx_No_GIC` 混编、8 区 MPU `9/9`、`FIQ` WCET `1~10` 拍）看板 |
| **`Leg2026-5`** | 2026-12-17 | 更新 `Radix-Max9` Mizar Z7 (`xc7z020-2`) 物理硅片 JTAG 验收通过 (`0xA909CAFE`, `1.918 IPC`, `WNS +18.011 ns`) 与 Zynq `S_AXI_HP0` Linux VMM 验收看板 |
| **`Leg2026-4`** | 2026-12-17 | 确立处理器核心家族统一品牌 `Leg Radix`（`Radix-Embedded3` · `Radix-RT4` · `Radix-Max9`），升级目录 `cores/radix-embedded3/`、`radix_embedded3_core.sv` 与三语技术手册 |
| **`Leg2026-3`** | 2026-12-17 | 正式发布首颗微控制器 IP 核 RTL、FreeRTOS 参考 MCU SoC、自检测试台、Mizar Z7 实板脚本及三语技术参考手册 |
| **`Leg2026-2`** | 2026-12-17 | 新增中 / 英 / 日三语架构规格与验收看板主页 |
| **`Leg2026-1`** | 2026-12-17 | 建立独立原生净室处理器 IP 核仓库 `Leg-RISC-Open-Source-Project-IP` |
