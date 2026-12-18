<div align="center">

<img src="./assets/leg_risc_horizontal.svg" width="420" alt="Leg RISC Logo" />

# Leg RISC — 处理器与多核互联 IP 核

10 款 SystemVerilog 处理器核与 2 款多核互联 IP。系统集成、固件和实板工程见 SoC 仓库。

**简体中文** · [English](./README.en.md) · [日本語](./README.ja.md) · [工作组首页](https://github.com/Leg-RISC-Open-Source-Project-Team) · [ISA 仓库](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA) · [SoC](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC)

[![CI](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP/actions/workflows/ci.yml/badge.svg)](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP/actions/workflows/ci.yml)

</div>

### Quick Start

```bash
git clone https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-IP.git
cd Leg-RISC-Open-Source-Project-IP
make sim      # Verilator / LegSCU
make lockstep # XSIM + QEMU / Legv7Max
python3 verification/legacy/smoke.py radix-max9
```

[7 款处理器启动测试](verification/legacy/) · [运行环境与逐指令结果](verification/legv7max/README.md)

---

## 已开源 IP

### 处理器核（由低到高）

| 代号 | 架构定位 | 核心特点 | 验证状态 | 技术手册 |
| :--- | :--- | :--- | :--- | :--- |
| [**Radix-Embedded0**](./cores/radix-embedded0/) | Legv6Embedded | 3 级极简管线 + 32-IRQ | Zynq-7020 实板通过（18% LUT，FreeRTOS） | [中](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Embedded0Plus**](./cores/radix-embedded0plus/) | Legv6Embedded | 2 级管线 + 1 拍快口 + MPU | Zynq-7020 实板通过（21% LUT，双核 1.65 IPC） | [中](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Embedded3**](./cores/radix-embedded3/) | Legv7Embedded | 3 级哈佛 + 硬件除法 + BASEPRI | Zynq-7020 单/四核实板通过（FreeRTOS） | [中](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-RT4**](./cores/radix-rt4/) | Legv7Realtime | 顺序双发 + TCM + 8 区 MPU + FIQ | Zynq-7020 实板通过（CoreMark 3.92） | [中](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max0**](./cores/radix-max0/) | Legv6Max | 1–4 核一致 SMP + MMU + VFP | Zynq-7020 实板通过（4 核 OS 2.96 IPC） | [中](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max0Plus**](./cores/radix-max0-plus/) | Legv7Max | 单发射顺序执行，4 项 TLB | QEMU 4,186/4,186 · 峰值 1.00 IPC | [中](./cores/radix-max0-plus/docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max0-plus/docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max0-plus/docs/RADIX_MAX0_PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max0Performance**](./cores/radix-max0-performance/) | Legv7Max | 受限双译 + 部分双发 + MMU | 仿真通过（A7 锁步 100%，双核 1.84 IPC） | [中](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max9**](./cores/radix-max9/) | Legv7Max | 乱序双发 + MMU + VFPv3 | Zynq-7020 实板通过（1.92 IPC，Linux VMM） | [中](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max9Performance**](./cores/radix-max9-performance/) | Legv7Max | 双宽解码，32 项 ROB，独立分支端口 | QEMU 4,186/4,186 · 峰值 2.00 IPC | [中](./cores/radix-max9-performance/docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max9-performance/docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max9-performance/docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**Radix-Max9Ultra**](./cores/radix-max9-ultra/) | Legv7Max | A32 四宽解码，64 项 ROB，最多六发射 | QEMU 4,186/4,186 · 峰值 4.00 IPC | [中](./cores/radix-max9-ultra/docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/radix-max9-ultra/docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/radix-max9-ultra/docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.ja.md) |

### 多核互联

| 代号 | 定位 | 核心特点 | 验证状态 | 技术手册 |
| :--- | :--- | :--- | :--- | :--- |
| [**LegFabric-MC**](./cores/leg-fabric-mc/) | 2–8 核共享互联 | 4 体交织 SRAM + 原子锁 + IPI | Zynq-7020 4 核 E3 实板通过（92% LUT） | [中](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| [**LegSCU**](./cores/leg-scu/) | 1–8 核一致性 SCU | 1 拍 D$ 侦听失效 + 全局独占监控 | 仿真通过（8 核 512/512 STREX，4 核 4,540 次侦听） | [中](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.ja.md) |

---

新核成绩来自 RTL 仿真。峰值取独立整数加法窗口。

[Changelog](CHANGELOG.md) · [Apache-2.0](LICENSE) · [Policy](PATENT_AND_TRADEMARK_POLICY.md)
