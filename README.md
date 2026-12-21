<div align="center">

<img src="./assets/leg_risc_horizontal.svg" width="420" alt="Leg RISC Logo" />

# Leg RISC — 处理器与多核互联 IP 核

10 款 SystemVerilog 处理器核与 3 款多核互联 IP。系统集成、固件和实板工程见 SoC 仓库。

**简体中文** · [English](./README.en.md) · [日本語](./README.ja.md) · [工作组首页](https://github.com/Leg-RISC-Open-Source-Project-Team) · [ISA 仓库](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA) · [SoC](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC)

[![CI](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP/actions/workflows/ci.yml/badge.svg)](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP/actions/workflows/ci.yml)

</div>

### Quick Start

```bash
git clone https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP.git
cd Leg-RISC-Open-Source-Project-IP
make sim
make lockstep
```

`make sim` 只需开源 Verilator。 `make lockstep` 需要 Python 3、Vivado XSIM、QEMU 和 Arm GCC。

[处理器启动测试](verification/legacy/) · [运行环境与逐指令结果](verification/legv7max/README.md)

---

## 已开源 IP

### 处理器系列

Max9、Max9Performance 和 Max9Ultra 共用参数化后端。Max0Plus 与 Max0Performance 共用另一套 RTL。Max0 独立实现。

<details open>
<summary><strong>Leg Radix-Max9 Series</strong>　Max9Ultra · Max9Performance · Max9</summary>

![Leg Radix-Max9 Series Microarchitecture](./assets/max9_architecture.png)

| 代号 | 架构定位 | 核心特点 | 验证状态 | 技术手册 |
| :--- | :--- | :--- | :--- | :--- |
| [**Max9Ultra**](./cores/radix-max9-ultra/)<br>`Simulation Verified` | Legv7Max | A32 4 宽解码 · 最多 6 发射<br>4 宽退休 · 64 项 ROB · IEEE-754 VFPv3-D16 | QEMU 54,287/54,287 · CRC32 ✓<br>异常 **11/11** · 峰值 **4.00 IPC** | [中](./cores/radix-max9-ultra/docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max9-ultra/docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max9-ultra/docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Max9Performance**](./cores/radix-max9-performance/)<br>`Simulation Verified` | Legv7Max | A32 2 宽解码 · 实测 4 发射<br>2 宽退休 · 32 项 ROB · IEEE-754 VFPv3-D16 | QEMU 54,287/54,287 · CRC32 ✓<br>异常 **11/11** · 峰值 **2.00 IPC** | [中](./cores/radix-max9-performance/docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max9-performance/docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max9-performance/docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Max9**](./cores/radix-max9/)<br>`Simulation Verified` · ROB 16 | Legv7Max | 乱序双发 + MMU + IEEE-754 VFPv3-D16 | QEMU 50,202/50,202；首发 8 项 ROB 版实板（1.92 IPC，Linux-Ready VMM/MMU 行为验收（未引导完整内核）） | [中](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.ja.md) |

</details>

<details>
<summary><strong>Leg Radix-Max0 Series</strong>　Max0Performance · Max0Plus · Max0</summary>

| 代号 | 架构定位 | 核心特点 | 验证状态 | 技术手册 |
| :--- | :--- | :--- | :--- | :--- |
| [**Max0Performance**](./cores/radix-max0-performance/)<br>`Simulation Verified` | Legv7Max | 受限双译 + 部分双发 + MMU | QEMU A7 **26/26** · 100%<br>双核 1.84 IPC | [中](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Max0Plus**](./cores/radix-max0-plus/)<br>`FPGA OOC` | Legv7Max | 单发射顺序执行，4 项 TLB | QEMU 54,156/54,156 · CRC32 ✓<br>双核 **1.54 IPC** · XC7Z020 **38,210 LUT**¹ | [中](./cores/radix-max0-plus/docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max0-plus/docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max0-plus/docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Max0**](./cores/radix-max0/)<br>`Board Tested` | Legv6Max | 1–4 核一致 SMP + MMU + VFP | Zynq-7020 实板通过（4 核 OS 2.96 IPC） | [中](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.ja.md) |

</details>

<details>
<summary><strong>Leg Radix-RT Series</strong>　RT4</summary>

| 代号 | 架构定位 | 核心特点 | 验证状态 | 技术手册 |
| :--- | :--- | :--- | :--- | :--- |
| [**RT4**](./cores/radix-rt4/)<br>`Board Tested` | Legv7Realtime | 顺序双发 + TCM + 8 区 MPU + FIQ | Zynq-7020 实板通过（CoreMark 3.92） | [中](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.ja.md) |

</details>

<details>
<summary><strong>Leg Radix-Embedded Series</strong>　Embedded3 · Embedded0Plus · Embedded0</summary>

| 代号 | 架构定位 | 核心特点 | 验证状态 | 技术手册 |
| :--- | :--- | :--- | :--- | :--- |
| [**Embedded3**](./cores/radix-embedded3/)<br>`Board Tested` | Legv7Embedded | 3 级哈佛 + 硬件除法 + BASEPRI | Zynq-7020 单/四核实板通过（FreeRTOS） | [中](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Embedded0Plus**](./cores/radix-embedded0plus/)<br>`Board Tested` | Legv6Embedded | 2 级管线 + 1 拍快口 + MPU | Zynq-7020 实板通过（21% LUT，双核 1.65 IPC） | [中](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Embedded0**](./cores/radix-embedded0/)<br>`Board Tested` | Legv6Embedded | 3 级极简管线 + 32-IRQ | Zynq-7020 实板通过（18% LUT，FreeRTOS） | [中](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.ja.md) |

</details>

### 多核互联

| 代号 | 定位 | 核心特点 | 验证状态 | 技术手册 |
| :--- | :--- | :--- | :--- | :--- |
| [**LegFabric-MC**](./cores/leg-fabric-mc/) | 2–8 核共享互联 | 4 体交织 SRAM + 原子锁 + IPI | Zynq-7020 4 核 E3 实板通过（92% LUT） | [中](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**LegSCU**](./cores/leg-scu/) | 1–8 核一致性 SCU | 1 拍 D$ 侦听失效 + 全局独占监控 | 仿真通过（8 核 512/512 STREX，4 核 4,540 次侦听） | [中](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**LegSLC**](./cores/leg-slc/) | 1–8 主共享 L3 SLC | 可配容量写回 + 旁路 + 1 拍侦听 | Verilator 严格模式 / XSIM 通过（106 命中，79 脏写回，117 侦听） | [中](./cores/leg-slc/docs/LEG_SLC_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/leg-slc/docs/LEG_SLC_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/leg-slc/docs/LEG_SLC_TECHNICAL_REFERENCE_MANUAL.ja.md) |

---

三款新核均逐字节比对 260 KiB 内存，另记 CRC32。异常用例含满 ROB 中断与回滚。峰值取独立 ADD 窗口，双核 IPC 为两核合计，LUT 为单核综合值。

[**CoreMark · 单轮 RTL 周期数**](verification/legv7max/benchmark/) · [TAGE](verification/legv7max/benchmark/tage.json)

| Max0Plus | Max9Performance | Max9Ultra |
| ---: | ---: | ---: |
| 308,830 | 206,467（`LEG_SYNC=1` 226,990） | 186,669（`LEG_SYNC=1` 220,212） |

¹ Max0Plus 的面积数据来自浮点流水线改动前的独立综合。

[Changelog](CHANGELOG.md) · [Apache-2.0](LICENSE) · [Policy](PATENT_AND_TRADEMARK_POLICY.md)

---

架构取舍、专利核验和验收由人负责。AI 协助编写 RTL、测试向量和三语文档。验证结论以 QEMU 锁步、Verilator / XSIM 仿真、综合或实板报告为准。
