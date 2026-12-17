# LegSCU — 原生净室 1–8 核侦听控制互联 IP（Snoop Control Unit）

> **所属项目**：`Leg RISC Open Source Project` · **版本标签**：`Leg2026-11` · **许可证**：`Apache-2.0`  
> **三语技术参考手册**：[**简体中文**](./docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.md) · [**English**](./docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.en.md) · [**日本語**](./docs/LEG_SCU_TECHNICAL_REFERENCE_MANUAL.ja.md)

`LegSCU`（`rtl/leg_scu.sv`）是面向 `Radix-Max0`、`Radix-Max0Performance` 与 `Radix-Max9` 多核集群正向设计的**原生净室参数化 1–8 核硬件缓存一致性侦听控制单元（Snoop Control Unit）**：

- **100% 专利结清的写穿侦听失效一致性（Write-Through Snoop Invalidation）**：任一核心向共享一致性存储区发起写入时，单周期自动广播物理字地址 `snoop_paddr` 并向所有开启 `ACTLR.SMP && SCTLR.C` 的对端核心置位 `snoop_valid[c]`，零周期延迟作废陈旧 L1 D-Cache 行，完全不触碰 2029+ 才到期的 MOESI 脏行迁移专利；
- **集中式多核全局独占监视器（Global `LDREX`/`STREX`/`CLREX` Monitor）**：内置轮转公平仲裁（Round-Robin）同拍 `STREX` 冲突裁决与普通写侦听预约失效；
- **标准 `PERIPHBASE + 0x0000` 寄存器窗**：兼容 `SCU_CTRL`、`SCU_CONFIG`、`SCU_CPU_PWR`（从核复位释放）、`SCU_INV_ALL` 与硬件遥测计数器。

```powershell
xvlog -sv rtl/leg_scu.sv tb/tb_leg_scu.sv
xelab tb_leg_scu -s sim_leg_scu
xsim sim_leg_scu -runall
```
