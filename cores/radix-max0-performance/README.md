# Radix-Max0Performance — Cortex-A7 级 `Legv7Max` 受限双译 + 顺序部分双发多核应用处理器

> **所属项目**：`Leg RISC Open Source Project` · **版本标签**：`Leg2026-11` · **许可证**：`Apache-2.0`  
> **三语技术参考手册**：[**简体中文**](./docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [**English**](./docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [**日本語**](./docs/RADIX_MAX0_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md)

`Radix-Max0Performance` 是 `Radix-Max0` 的 **`Legv7Max`（ARMv7-A / Cortex-A7 级）性能升级版**，在保持极高能效比与顺序执行简洁性的同时，引入 **96-bit 跨界双取指 + 非对称受限双译码 + 顺序部分双发射** 微架构：

- **完整 `Legv7Max` 指令集（`-mcpu=cortex-a7 -mfpu=vfpv3-d16`）**：`A32` + `T16`/`T32` Thumb-2 无缝混编、硬件 `SDIV`/`UDIV`、`MOVW`/`MOVT` 1 周期融合前递、`IT` 谓词块、位域（`BFI`/`UBFX`/`SBFX`）、`LDREX`/`STREX`、二级 `VMSAv7` MMU（`TTBR0`/`TTBR1`/`TTBCR`/`ASID`）与 32 寄存器 `VFPv3-D16`；
- **非对称受限双译 + 部分双发**：主槽全功能译码 + 副槽受限快速译码（覆盖 `ALU`/`MOVT`/位域/分支折叠/单字访存/纯寄存器 `VFP`），搭配主全功能 ALU + 副轻量 ALU（免额外乘法/除法器面积开销），单核热核实测 **`1.560 IPC`**；
- **QEMU `-cpu cortex-a7` 逐指令双发射锁步**：26 套覆盖 A32/T32/MMU+COW/VFPv3，位级校验 **`278,487 / 278,522`（`99.9874%`，`23/26` 套 `100.000%` 零差异，实测 `1,499` 次部分双发）**；
- **双核一致性 SMP 集群（`NUM_CORES = 2` 默认，支持 `1..4`）**：`tb/tb_radix_max0_perf_dual.sv` 100% 通过（`0xA702CAFE`，`2,791` 次双发，`LegSCU` 写侦听 + `LegDIC` `SGI`/`PPI #29` + 4KB `COW` + `VFPv3` 全通过）。
