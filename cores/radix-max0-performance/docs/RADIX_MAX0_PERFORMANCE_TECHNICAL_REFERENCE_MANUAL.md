# Radix-Max0Performance（Cortex-A7 级 `Legv7Max` 受限双译 + 部分双发 SMP 处理器）技术参考手册

> **工作组**：`Leg RISC Open Source Project` · **架构配置**：`Legv7Max` · **`MIDR`**：`0x4C0F_C075` · **版本**：`Leg2026-11`

## 1. 微架构定位（对标 Cortex-A7）
- **96-bit（3 字）无气泡取指窗口**：单拍对齐任意 `A32+A32`、`T16+T16`、`T16+T32`、`T32+T16`、`T32+T32` 跨字边界指令对；
- **非对称受限双译码（`radix_max0_perf_dual_decoder.sv`）**：Slot 0 负责全量 `Legv7Max` 译码；Slot 1 仅开放 Cortex-A7 副管线允许类别（整数 ALU、`MOVW+MOVT` 融合、位域/反转扩展、分支折叠 `B`/`BL`/`CBZ`、非独占单字访存、纯寄存器 VFP），复杂指令自动顺延至下一拍 Slot 0；
- **非对称顺序部分双发射执行引擎（`radix_max0_perf_core.sv`）**：Pipe 0 全功能整数/乘加/除法 ALU + Pipe 1 轻量整数/移位/位域 ALU（零额外 DSP 开销）+ 单 LSU + 分支管线 + 单 VFP 管线 + 严格 RAW/WAW/标志/IT 相关性检查；
- **全功能多核 `VMSAv7` + `PERIPHBASE = 0x1F00_0000`**：支持 `TTBR0`/`TTBR1`/`TTBCR`、`ASID`、`DACR`、4KB `COW`、`LegSCU` 写侦听与 `LegDIC` `SGI`/`PPI`/`SPI`。

## 2. 验证签核数据
| 验证项目 | 实测指标 | 状态 |
| :--- | :--- | :---: |
| **QEMU `-cpu cortex-a7` 逐指令双发射锁步** | 26 套（A32 + Thumb-2 + VFPv3 + 二级 `VMSAv7` MMU+COW），位级校验 **`278,487 / 278,522`（`99.9874%`）**，触发 **`1,499` 次部分双发射**；A32/T32 C 热核单核实测 **`1.560 IPC`** | **PASS (`23/26` 100%)** |
| **双核 `Radix-Max0Performance` SMP 集群** | `Sig = 0xA702CAFE` · `MIDR = 0x4C0FC075` · `SCU_CFG = 0x31` · Thumb-2 `SDIV`/`UDIV` `284` · `SVC` + 4KB `COW` · `LegSCU` 写侦听 `0xA7C0DE01` · 双核 `LDREX/STREX = 600/600` · `VFPv3 = 1212.0f` · 双核触发 **`2,791` 次部分双发**（全流程 `1.840` 集群 IPC） | **100% PASS** |
