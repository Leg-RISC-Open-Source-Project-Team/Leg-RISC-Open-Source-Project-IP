# Changelog — Leg-RISC-Open-Source-Project-IP

本仓库遵循工作组统一版本规范：**`Leg<YYYY>-<N>`**。

---

## [`Leg2026-3`] — 2026-12-17

- **正式开源发布 `Embedded3` (`Legv7Embedded`) 32 位微控制器 IP 核**（[`cores/embedded3/`](./cores/embedded3/)）：
  - **厂商中立 SystemVerilog-2012 核心与双参考 SoC**：`embedded3_core.sv`、`legv7_pkg.sv`、`legv7_t32_decoder.sv`、`legv7_a32_decoder.sv`、`legv7_alu_shifter.sv`、极简裸机基准封装 `embedded3_soc.sv` 及完整 FreeRTOS 微控制器参考系统 `embedded3_mcu_soc.sv`（16KB 奇偶双体 ROM + 16KB 零等待 SRAM + 双硬件自动重载定时器 + 32 字遥测邮箱）；
  - **QEMU 11.1.0 逐指令锁步边界闭环修复**：合入 `LSR/ASR #32` 与 `RRX` 立即数移位边界、`SMULL` 64 位有符号高字扩展以及 `MRS Rd, APSR/xPSR` 的 `EPSR.T` 读零规范；
  - **未修改版 FreeRTOS V11.1.0 (`GCC/ARM_CM3/port.c`) 实板与仿真套件**：提供裸机自检测试台 `tb_embedded3.sv`（`0xE303CAFE`，`0.879 IPC`）、FreeRTOS 三任务抢占 + 3 层嵌套中断测试台 `tb_emb3_freertos.sv`（`0x50415353`，`14/14` 检查通过）以及 Mizar Z7 (`xc7z020clg400-2`) 综合与 JTAG 实时回读 Tcl 脚本；
  - **撰写并发布中/英/日《Embedded3 处理器技术参考手册与集成指南 (TRM)》**：[`EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md`](./cores/embedded3/docs/EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [`.en.md`](./cores/embedded3/docs/EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · [`.ja.md`](./cores/embedded3/docs/EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md)。

---

## [`Leg2026-2`] — 2026-12-17

- 新增中文（[`README.md`](./README.md)）、英文（[`README.en.md`](./README.en.md)）与日文（[`README.ja.md`](./README.ja.md)）三语架构与实板验收看板文档。

---

## [`Leg2026-1`] — 2026-12-17

- 建立 **Leg RISC Open Source Project** 独立原生净室处理器 IP 核仓库 `Leg-RISC-Open-Source-Project-IP`，与上游指令集规范仓 [`Leg-RISC-Open-Source-Project-ISA`](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA) 解耦。
- 发布 `Embedded3`、`RT4`、`Max9` 三颗净室核心架构规格与 Mizar Z7 (`xc7z020-2`) 实板验收看板；RTL 代码按验收门禁流程在本地完成全套硬件与 OS 验收签收后推入。
