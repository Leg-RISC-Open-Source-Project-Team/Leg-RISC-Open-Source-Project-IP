# `Radix-Max9` — Clean-Room `Legv7Max` 2-Wide Out-of-Order Application Processor & Zynq Linux SoC

**简体中文** · [**完整技术参考手册 (TRM)**](./docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md) · [**English TRM**](./docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.en.md) · [**日本語 TRM**](./docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.ja.md)

[![Core](https://img.shields.io/badge/Core-Radix--Max9_(2--Wide_OoO)-0F172A)](./rtl/radix_max9_core.sv)
[![Release](https://img.shields.io/badge/Release-Leg2026--8-2563EB)](../../CHANGELOG.md)
[![Profile](https://img.shields.io/badge/ISA-Legv7Max_(VMSAv7_MMU_%2B_VFPv3)-16A34A)](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA)
[![Linux VMM](https://img.shields.io/badge/Linux_VMM_%26_Mizar_Z7_Silicon-PASSED_(1.918_IPC)-059669)](#快速仿真上手)
[![License](https://img.shields.io/badge/License-Apache--2.0-7C3AED)](../../LICENSE)

---

## 核心摘要

**`Radix-Max9`** 是 **Leg RISC Open Source Project** **`Leg Radix`** 处理器家族的旗舰 **32 位乱序双发射超标量（2-Wide Out-of-Order Superscalar）应用处理器 IP 核**，配套提供完整的 **Zynq-7020 `S_AXI_HP0` (64MB DDR3) Linux SoC 子系统**：

- **乱序双发射超标量微架构**：64-bit 双字取指 + `gshare` PHT/BTB 分支预测 + 双路 `A32`/`T32` 译码 + **三域 Tomasulo 寄存器重命名（整数 `RAT`、32 寄存器浮点 `VRAT`、条件码 `FRAT`）** + **8 项双按序退休 Smith-Pleszkun 重排序缓冲（ROB）** + **4 并发乱序执行管道**（理论峰值 **`2.000 IPC`**，Mizar Z7 物理硅片 JTAG 实测 **`1.918 IPC`**）；
- **完整 `VMSAv7` 虚拟存储与 `VFPv3-D16` 浮点**：支持 1MB Section 与 4KB Small Page 二级硬件页表遍历（PTW）、`TTBR0`/`TTBR1` (`TTBCR.N`) 用户/内核空间硬件切分、8-bit `ASID` (`CONTEXTIDR`) 免全刷 TLB、`TPIDR*` TLS 寄存器、写时复制（`COW`）精确重执行，以及 **`FPEXC.EN` 惰性浮点上下文切换**；
- **双形态 RTL 交付**：
  - [`rtl/`](./rtl/)：零等待紧耦合单芯片形态（`51,549` Slice LUT 装入单颗 `xc7z020-2` 物理硅片并通过 JTAG `0xA909CAFE` 实测）；
  - [`linux_soc/`](./linux_soc/)：带多周期总线握手、64-bit AXI3 `M_AXI_HP0` DDR3 主接口、16550A `ttyS0` 串口、64-bit `clocksource`/`clockevents` 定时器、中断控制器与主线 Linux 设备树的完整应用处理器 SoC（`0x4C4E5839 "LNX9"` 全套内核 VMM + 用户态 `/init` 验收通过）。

---

## 目录结构

| 目录 / 文件 | 说明 |
| :--- | :--- |
| [`docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md`](./docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md) | **《Radix-Max9 处理器技术参考手册与 Linux SoC 集成指南》**（Tomasulo/ROB 乱序管线、CP15 `VMSAv7` MMU 寄存器表、二级 PTW、`VFPv3-D16` 惰性切换与 Zynq DDR3 Linux 地址映射） |
| [`rtl/radix_max9_core.sv`](./rtl/radix_max9_core.sv) · [`rtl/max9_core.sv`](./rtl/max9_core.sv) | `Radix-Max9` 乱序双发射核心顶层（100% 厂商中立 SystemVerilog-2012） |
| [`rtl/legv7_vfp_unit.sv`](./rtl/legv7_vfp_unit.sv) | 32 单精度寄存器 IEEE-754 `VFPv3-D16` 浮点算术与比较单元 |
| [`rtl/max9_soc.sv`](./rtl/max9_soc.sv) · [`tb/tb_max9.sv`](./tb/tb_max9.sv) | 零等待裸机二级页表 + `VFPv3` + 超标量 IPC 测量 SoC 与自检测试台（`0xA909CAFE`, `1.918 IPC`） |
| [`linux_soc/`](./linux_soc/) | **Zynq `S_AXI_HP0` 64MB DDR3 Linux SoC**（含 [`max9_zynq_linux_soc.sv`](./linux_soc/rtl/max9_zynq_linux_soc.sv)、设备树 [`legv7_max9_zynq.dts`](./linux_soc/dts/legv7_max9_zynq.dts)、Vivado BD 脚本及内核 VMM + `/init` 验收测试台 [`tb_max9_zynq_linux.sv`](./linux_soc/tb/tb_max9_zynq_linux.sv)） |
| [`leg_radix_max9.core`](./leg_radix_max9.core) · [`RELEASE_MANIFEST.json`](./RELEASE_MANIFEST.json) | FuseSoC `CAPI=2` 核心描述文件与实板/Linux 验收溯源清单 |

---

## 快速仿真上手

```bash
# 1. 运行 Radix-Max9 乱序双发射 + 二级页表 + VFPv3 裸机基准测试 (期望输出 0xA909CAFE, Kernel IPC = 1.918)
xvlog --sv -f tb/filelist.f && xelab tb_max9 -s sim_max9 && xsim sim_max9 -R -onfinish quit

# 2. 进入 linux_soc/ 运行 Zynq S_AXI_HP0 DDR3 Linux VMM + MODE_USR /init + COW + 惰性 VFP 验收仿真 (期望输出 0x4C4E5839 'LNX9')
cd linux_soc && xvlog --sv -f tb/filelist_linux.f && xelab tb_max9_zynq_linux -s sim_linux && xsim sim_linux -R -onfinish quit
```
