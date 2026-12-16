# `Radix-Embedded3` — Clean-Room `Legv7Embedded` 32-bit Microcontroller IP Core

**简体中文** · [**完整技术参考手册 (TRM)**](./docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [**English TRM**](./docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · [**日本語 TRM**](./docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md)

[![Core](https://img.shields.io/badge/Core-Radix--Embedded3-0F172A)](./rtl/embedded3_core.sv)
[![Release](https://img.shields.io/badge/Release-Leg2026--4-2563EB)](../../CHANGELOG.md)
[![Profile](https://img.shields.io/badge/ISA-Legv7Embedded_(T16%2FT32)-16A34A)](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA)
[![FreeRTOS](https://img.shields.io/badge/FreeRTOS_V11.1.0-Silicon_Verified_(8.89M_Cycles)-059669)](#快速仿真与实板复现)
[![License](https://img.shields.io/badge/License-Apache--2.0-7C3AED)](../../LICENSE)

---

## 核心摘要

**`Radix-Embedded3`** 是 **Leg RISC Open Source Project** 首颗完成 **QEMU 11.1.0 逐指令锁步 + Mizar Z7 (`xc7z020-2`) 物理硅片 JTAG 验收 + 零修改主线 FreeRTOS V11.1.0 (`GCC/ARM_CM3/port.c`) 888.69 万拍实板烤机** 并正式开源发布的 32 位微控制器 IP 核：

- **指令集**：`Legv7Embedded`（16/32 位混合 `T16`/`T32`，含 `IT` 条件执行块、单拍 `MUL`/`UMULL`/`SMULL`、硬件 `SDIV`/`UDIV`、位域操作 `BFI`/`UBFX`/`CLZ`/`RBIT`/`REV*`、`LDRD`/`STRD`、`TBB`/`TBH`、`LDREX`/`STREX`）；
- **微架构**：3 级哈佛顺序流水线 + 零等待组合读地址 `LDR` + 写后紧邻读四字节通道前递旁路（理论峰值 **`1.000 IPC`**，实测算子核 **`0.879 IPC`**，FreeRTOS 持续运行 **`0.724 IPC`**）；
- **异常与中断**：双堆栈指针 `MSP`/`PSP` + 内置净室 **`LegVIC`**（24-bit `SysTick`、`PendSV`、`SVCall`、8 路外部 IRQ、**高 4 位 `0xF0` 动态优先级仲裁**、`BASEPRI`/`BASEPRI_MAX`/`PRIMASK`/`FAULTMASK`、`CCR.STKALIGN=1` 自动 8 字节异常栈帧对齐）。

---

## 目录结构

| 目录 / 文件 | 说明 |
| :--- | :--- |
| [`docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md`](./docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) | **《Radix-Embedded3 处理器技术参考手册与集成指南》**（微架构、流水线状态机、全套指令表、PPB 逐位寄存器手册、总线时序与 FreeRTOS 移植规范） |
| [`rtl/embedded3_core.sv`](./rtl/embedded3_core.sv) | `Radix-Embedded3` 处理器核心顶层（100% 厂商中立 SystemVerilog-2012） |
| [`rtl/legv7_t32_decoder.sv`](./rtl/legv7_t32_decoder.sv) | 纯净室 `T16`/`T32` 译码器（含 `PATENT_EPOCH` 法定专利静态门控） |
| [`rtl/legv7_alu_shifter.sv`](./rtl/legv7_alu_shifter.sv) | 桶形移位器、标志生成 ALU、32/64 位乘法器与统一幅值 `SDIV`/`UDIV` 除法器 |
| [`rtl/embedded3_mcu_soc.sv`](./rtl/embedded3_mcu_soc.sv) | **FreeRTOS 参考 MCU SoC**（16KB 奇偶分体 ROM + 16KB 零等待 SRAM + 双硬件定时器 `TMR0`/`TMR1` + 32 字遥测邮箱） |
| [`rtl/embedded3_soc.sv`](./rtl/embedded3_soc.sv) | 极简裸机基准测试与硬件周期精确 IPC 测量窗口 SoC |
| [`tb/tb_embedded3.sv`](./tb/tb_embedded3.sv) · [`tb/tb_emb3_freertos.sv`](./tb/tb_emb3_freertos.sv) | 裸机自检测试台（`0xE303CAFE`）与未修改版 FreeRTOS V11.1.0 三任务 + 3 层嵌套中断测试台（`0x50415353`, `checks=0x3FFF`） |
| [`sw/baremetal/`](./sw/baremetal/) · [`sw/freertos_demo/`](./sw/freertos_demo/) | 裸机基准汇编与 FreeRTOS 三任务抢占测试源码、链接脚本及预构建 `.hex` 镜像 |
| [`fpga/mizar_z7/`](./fpga/mizar_z7/) | Mizar Z7 (`xc7z020clg400-2`) 物理开发板顶层封装、JTAG `BSCANE2` 遥测桥、XDC 约束与一键综合/实板回读 Tcl 脚本 |
| [`leg_radix_embedded3.core`](./leg_radix_embedded3.core) · [`RELEASE_MANIFEST.json`](./RELEASE_MANIFEST.json) | FuseSoC `CAPI=2` 核心描述文件与版本溯源清单 |

---

## 快速仿真与实板复现

```bash
# 1. 运行裸机指令集 + 专利门控 + IPC 基准自检 (Verilator 或 Vivado XSIM)
xvlog --sv -f tb/filelist.f && xelab tb_embedded3 -s sim_bare && xsim sim_bare -R -onfinish quit

# 2. 运行未修改版 FreeRTOS V11.1.0 三任务抢占与嵌套中断闭环仿真
xvlog --sv -f tb/filelist_freertos.f && xelab tb_emb3_freertos -s sim_frtos && xsim sim_frtos -R -onfinish quit

# 3. 综合生成 Mizar Z7 (xc7z020-2) FreeRTOS 实板比特流并通过 JTAG 实时回读遥测
vivado -mode batch -source fpga/mizar_z7/build_mizar_z7_freertos.tcl
xsdb fpga/mizar_z7/verify_mizar_z7_jtag.tcl
```
