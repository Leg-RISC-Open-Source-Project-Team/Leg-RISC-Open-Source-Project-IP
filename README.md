<div align="center">

<img src="./assets/leg-risc-logo.jpg" width="200" alt="Leg RISC Open Source Project Logo" />

# Leg RISC Open Source Project — Leg Radix Processor & Interconnect IP Cores

### 原生净室（Clean-Room）多核一致性互联、`Leg v7` / `Leg v6` 全系处理器 IP 核与系统验证平台
*Vendor-Neutral SystemVerilog-2012 Processor & Multi-Core Coherency Interconnect IP Portfolio*

**简体中文** · [**English**](./README.en.md) · [**日本語**](./README.ja.md)

[![Working Group](https://img.shields.io/badge/Org-Leg--RISC--Open--Source--Project--Team-0F172A)](https://github.com/Leg-RISC-Open-Source-Project-Team)
[![Release](https://img.shields.io/badge/Release-Leg2026--12-2563EB)](./CHANGELOG.md)
[![Interconnect](https://img.shields.io/badge/Interconnect-LegFabric--MC_%7C_LegSCU-0284C7)](./cores/leg-scu/)
[![Leg v7 Cores](https://img.shields.io/badge/Leg_v7-Embedded3_%7C_RT4_%7C_Max0Performance_%7C_Max9-059669)](./cores/radix-max0-performance/)
[![Leg v6 Cores](https://img.shields.io/badge/Leg_v6_(v7--Compat)-Embedded0_%7C_Embedded0Plus_%7C_Max0-16A34A)](./cores/radix-max0/)
[![License](https://img.shields.io/badge/License-Apache--2.0-7C3AED)](./LICENSE)

[**工作组首页**](https://github.com/Leg-RISC-Open-Source-Project-Team) · [**`LegFabric-MC`**](./cores/leg-fabric-mc/) · [**`LegSCU`**](./cores/leg-scu/) · [**`Radix-Embedded0`**](./cores/radix-embedded0/) · [**`Radix-Embedded0Plus`**](./cores/radix-embedded0plus/) · [**`Radix-Embedded3`**](./cores/radix-embedded3/) · [**`Radix-RT4`**](./cores/radix-rt4/) · [**`Radix-Max0`**](./cores/radix-max0/) · [**`Radix-Max0Performance`**](./cores/radix-max0-performance/) · [**`Radix-Max9`**](./cores/radix-max9/) · [**上游 ISA 仓库**](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA)

</div>

---

## 全系已开源发布硬件 IP 核与系统级验证总览（9 大原生净室 IP 模块 · `Leg2026-12`）

| IP 代号 | 架构代际 / 配置 | 顶层与参考 SoC 模块 | 核心微架构、QEMU 锁步与 OS / 实板验证成绩 | 技术参考手册（中 / 英 / 日） |
| :--- | :---: | :--- | :--- | :--- |
| **[`LegFabric-MC`](./cores/leg-fabric-mc/)** | `2..8` 核共享互联 | `leg_fabric_mc.sv` · `radix_embedded3_mc_cluster.sv` | 4 体纯 `RAM64M` 交织 SRAM + 全局 `LDREX`/`STREX` + 32 自旋锁 + IPI；**Mizar Z7 4 核 E3 实板 JTAG 签核通过 (`0x4D435041`, `WNS +17.83 ns`)** + **4 核 FreeRTOS V11.1.0 并发环形队列 `2.742 IPC`** | [**中文**](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.en.md) · [**JA**](./cores/leg-fabric-mc/docs/LEGFABRIC_MC_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`LegSCU`](./cores/leg-scu/)** | `1..8` 核缓存一致 SCU | `leg_scu.sv` | 独立可复用 1 周期写穿 L1 D$ 侦听失效广播器 + 全局 `LDREX`/`STREX` 仲裁器 + `PERIPHBASE + 0x0000` 寄存器；**4 核独立自检 & 4 核 `LegSMP-OS` (`4,540` 次硬件侦听失效) 100% 通过** | [**中文**](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.en.md) · [**JA**](./cores/leg-scu/docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Embedded0`](./cores/radix-embedded0/)** | `Leg v6` / `Legv6Embedded` (M0) | `radix_embedded0_core.sv` · `radix_embedded0_mcu_soc.sv` | 3 级极简管线 (`CPUID=0x4C06C200`) + 2-bit `LegVIC`；**QEMU `cortex-m0` 双模式 15/15 套 `100.000%` 零差异** + **未修改原版 FreeRTOS (`GCC/ARM_CM0`) 通过 (`0.721 IPC`)** + **Mizar Z7 单核实板通过 (`9,584` LUT `18.0%`, `WNS +18.53 ns`, `0xE600CAFE`)** | [**中文**](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.en.md) · [**JA**](./cores/radix-embedded0/docs/RADIX_EMBEDDED0_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Embedded0Plus`](./cores/radix-embedded0plus/)** | `Leg v6` / `Legv6Embedded` (M0+) | `radix_embedded0plus_core.sv` · `radix_embedded0plus_dual_mcu_soc.sv` | **2 级零气泡管线** + SRAM `VTOR` + **1 拍 `IOPORT`** + **8 区 `PMSAv6` MPU**；**QEMU `cortex-m0` 7/7 套 `100.000%` 零差异** + **双核并发原版 FreeRTOS (`1.646 IPC`)** + **Mizar Z7 单核实板通过 (`11,385` LUT `21.4%`, `WNS +18.53 ns`, `VTOR`+MPU+快口 `0xE60BCAFE`)** | [**中文**](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.en.md) · [**JA**](./cores/radix-embedded0plus/docs/RADIX_EMBEDDED0PLUS_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Max0`](./cores/radix-max0/)** | `Leg v6` / `Legv6SMP` (`MPCore` 级) | `radix_max0_core.sv` · `radix_max0_cluster.sv` | 1–4 核 `LegSCU` + `LegDIC` + 二级 `VMSAv6/v7` MMU + VFP；**QEMU `arm11mpcore` 4/4 套 `100.000%` 零差异** + **4 核 `LegSMP-OS` (`2.962 IPC`, `473` 迁移)** + **Mizar Z7 单核实板通过 (`42,138` LUT `79.2%`, `WNS +18.39 ns`, MMU+VFP+SGI `0x114CCAFE`)** | [**中文**](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.en.md) · [**JA**](./cores/radix-max0/docs/RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Max0Performance`](./cores/radix-max0-performance/)** | `Legv7Max` (A7 级部分双发) | `radix_max0_perf_core.sv` · `radix_max0_perf_cluster.sv` | **96-bit 取指 + 受限双译 + 顺序部分双发** (`MIDR=0x4C0FC075`, `SDIV`/`UDIV`, `VFPv3-D16`, `TTBR0/1` MMU)；**QEMU `cortex-a7` `99.9874%` (`23/26` 套 `100%`，单核热核 `1.560 IPC`)** + **双核 SMP 集群 (`2,791` 次双发，`0xA702CAFE`) 通过** | [**中文**](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [**JA**](./cores/radix-max0-performance/docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Embedded3`](./cores/radix-embedded3/)** | `Legv7Embedded` (M3 级) | `radix_embedded3_core.sv` · `embedded3_mcu_soc.sv` | 3 级哈佛零等待 + `SDIV`/`UDIV` + 4-bit `BASEPRI` `LegVIC`；**Mizar Z7 单核实板未修改 FreeRTOS 888.69 万拍零故障 + 4 核实板 JTAG 通过** | [**中文**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · [**JA**](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-RT4`](./cores/radix-rt4/)** | `Legv7Realtime` (R4 级) | `radix_rt4_core.sv` · `rt4_soc.sv` | 顺序双发射 + `ITCM`/`DTCM` + 8 区 `PMSAv7` MPU + 独立 `FIQ`；**Mizar Z7 实板 `1.602 IPC` + CoreMark `3.92`/`3.74` CM/MHz + FreeRTOS `ARM_CRx` 通过** | [**中文**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.en.md) · [**JA**](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.ja.md) |
| **[`Radix-Max9`](./cores/radix-max9/)** | `Legv7Max` (A9 级乱序双发) | `radix_max9_core.sv` · `max9_zynq_linux_soc.sv` | 乱序双发射（Tomasulo RAT + 8 项 ROB）+ 二级 `VMSAv7` MMU + `VFPv3-D16`；**Mizar Z7 实板 `1.918 IPC` + Zynq `S_AXI_HP0` DDR3 Linux VMM 通过** | [**中文**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md) · [**EN**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.en.md) · [**JA**](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.ja.md) |

---

## `Leg20xx-x` 提交记录

| 版本 / 提交标识 | 日期 | 说明 |
| :---: | :---: | :--- |
| **`Leg2026-12`** | 2026-12-17 | **新增单核 `Radix-Embedded0` (`18.02%` LUT, `0xE600CAFE`)、单核 `Radix-Embedded0Plus` (`21.40%` LUT, `0xE60BCAFE`) 与单核 `Radix-Max0` (`79.21%` LUT, MMU+VFP+SGI `0x114CCAFE`) 三套 Mizar Z7 (`xc7z020clg400-2`) 物理 FPGA 实板 JTAG 签核报告** |
| **`Leg2026-11`** | 2026-12-17 | **开源发布独立多核缓存一致侦听控制 IP `LegSCU`（`cores/leg-scu/`）与 Cortex-A7 级受限双译+部分双发核 `Radix-Max0Performance`（`cores/radix-max0-performance/`，QEMU `cortex-a7` 锁步 `99.9874%` & 双核 SMP 通过）；同步合入全套验证成果：`Leg v6` 全系 26/26 套 QEMU `100.000%` 零差异锁步、未修改 FreeRTOS V11.1.0（M0 / 双核 M0+ / 4 核 E3）3/3 套通过及 4 核 `Radix-Max0` `LegSMP-OS` 抢占式虚存 OS 通过** |
| **`Leg2026-10`** | 2026-12-17 | 统一 `Leg Radix` 命名体系，将 `MPCore` 级应用核正式定名为 `Radix-Max0` |
| **`Leg2026-9`** | 2026-12-17 | 发布多核互联 `LegFabric-MC`（Mizar Z7 4 核 E3 实板签核通过）及 `Leg v6` 家族 `Radix-Embedded0` / `Radix-Embedded0Plus` / `Radix-Max0` |
| **`Leg2026-7/8`** | 2026-12-17 | 开源发布 `Radix-RT4` (`Legv7Realtime`) 与 `Radix-Max9` (`Legv7Max`) |
| **`Leg2026-3`** | 2026-12-17 | 首发开源 `Radix-Embedded3`、FreeRTOS 参考 SoC 与三语 TRM |
