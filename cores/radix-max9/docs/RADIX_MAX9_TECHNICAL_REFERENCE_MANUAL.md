# Legv7 `Radix-Max9` 处理器 IP 核技术参考手册与 Linux SoC 集成指南
### *Radix-Max9 Technical Reference Manual (TRM) & Zynq DDR3 Linux SoC Guide*

- **所属工作组**：Leg RISC Open Source Project (`Leg-RISC-Open-Source-Project-Team`)
- **处理器家族**：**`Leg Radix`**（`Radix-Embedded3` · `Radix-RT4` · `Radix-Max9`）
- **硬件仓库**：`Leg-RISC-Open-Source-Project-IP`（路径：`cores/radix-max9/`）
- **上游架构规范**：`Leg-RISC-Open-Source-Project-ISA`（`Legv7Max` Profile）
- **文档与 RTL 版本**：**`Leg2026-7`**（`PATENT_EPOCH = 2026` 默认基线）
- **硬件开源许可**：Apache License 2.0（`SPDX-License-Identifier: Apache-2.0`）
- **多语言手册导航**：**简体中文（完整版）** · [**English Summary**](./RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.en.md) · [**日本語サマリー**](./RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.ja.md)

---

## 目录

1. [架构概述与净室乱序微架构专利合规](#1-架构概述与净室乱序微架构专利合规)
2. [乱序双发射超标量管线（Tomasulo RAT + 16 项双退休 ROB）](#2-乱序双发射超标量管线tomasulo-rat--16-项双退休-rob)
3. [8 特权模式程序员模型与 32 寄存器 `VFPv3-D16` 浮点引擎](#3-8-特权模式程序员模型与-32-寄存器-vfpv3-d16-浮点引擎)
4. [CP15 系统控制与 `VMSAv7` 二级硬件 MMU 寄存器手册](#4-cp15-系统控制与-vmsav7-二级硬件-mmu-寄存器手册)
5. [二级硬件页表遍历器（PTW）、`COW` 与惰性浮点切换](#5-二级硬件页表遍历器ptwcow-与惰性浮点切换)
6. [硬件顶层接口与 Zynq `S_AXI_HP0` 64MB DDR3 Linux SoC](#6-硬件顶层接口与-zynq-s_axi_hp0-64mb-ddr3-linux-soc)
7. [主线 Linux 内核设备树（DTB）与软件引导指南](#7-主线-linux-内核设备树dtb与软件引导指南)
8. [Mizar Z7 物理硅片、QEMU 锁步与 Linux VMM 验收实测数据](#8-mizar-z7-物理硅片qemu-锁步与-linux-vmm-验收实测数据)

---

## 1. 架构概述与净室乱序微架构专利合规

### 1.1 核心定位

**`Radix-Max9`** 是 **Leg RISC Open Source Project** **`Leg Radix`** 家族面向嵌入式 Linux 应用处理器、边缘智能网关与异构多核主控场景正向设计的 **32 位双发射乱序执行（2-Wide Out-of-Order Superscalar）处理器 IP 核**，完整实现上游 **`Legv7Max`** 指令集配置（`A32` + `T16`/`T32` + `VMSAv7` 虚拟内存管理单元 + `VFPv3-D16` 硬件单精度浮点 + 初代 `SMC` 安全监控态）。

### 1.2 核心规格总览

| 规格维度 | `Radix-Max9` 实现指标 |
| :--- | :--- |
| **前端与分支预测** | 64-bit/拍物理/虚拟取指 + 1993 McFarling `gshare` PHT & BTB 零气泡循环预测 + 双路 `A32`/`T32` 并行译码 |
| **寄存器重命名** | 双路 **Tomasulo 重命名表（RAT）**：覆盖当前模式 16 个整数 GPR (`rat_tag`)、32 个单精度浮点寄存器 (`vrat_tag`) 与条件标志位 (`frat_tag`)，含同拍双指令对内依赖前递 |
| **重排序与退休** | **16 项 Smith-Pleszkun 环形重排序缓冲（ROB）**，支持**每拍按序双退休（2-Wide In-Order Commit）**，精确恢复分支误预测与 Data/Prefetch Abort |
| **4 并发执行管道** | **Pipe 0 (`CDB0`)**：1 拍乱序快速整数/分支 ALU 0；**Pipe 1 (`CDB1`)**：1 拍乱序快速整数 ALU 1；**Pipe 2 (`CDB2`)**：流水线 32/64b 乘除与 **IEEE-754 `VFPv3-D16`**；**Pipe 3 (`LSU`)**：L1 D$ + **二级硬件 `VMSAv7` MMU/PTW** |
| **理论 / 实测 IPC** | 理论峰值 **`2.000 IPC`** · **Mizar Z7 物理硅片 JTAG 实测算子持续 `1.918 IPC` (`257 inst / 134 cyc`)** |
| **特权模式** | 8 种模式：`USR`, `SYS`, `SVC`, `IRQ`, `FIQ`, `ABT`, `UND`, **`MON` (`0x16` 初代 `SMC`)**，完整支持 `SRS`/`RFE` 与 `LDM^`/`STM^` |
| **硅片资源与时序** | 单颗 Zynq-7020 (`xc7z020-2`)：**`51,549 / 53,200` Slice LUT (`96.90%`)**、`10,023` FF (`9.42%`)、`12` DSP48E1、**`WNS = +18.011 ns`** (`0` 违例) |

### 1.3 乱序微架构专利红线规避设计

`Radix-Max9` 严格对照 `Leg-RISC-Open-Source-Project-ISA` 核实的 47 项专利期满表设计每一个微架构模块：

| 专利合规边界 | 受控有效专利号（到期日） | `Radix-Max9` 净室公有领域实现方案 |
| :--- | :--- | :--- |
| **禁止零周期 `MOV` 重命名消除** | `US10528355B2`（`2037+` 红线） | 所有 `MOV` 指令均分配独立 ROB 项并经 1 拍 ALU 执行写回 CDB，绝不在 RAT 层直接指针别名折叠 |
| **禁止顺序/乱序动态切换** | `US11194577B2`（`2037-03-09` 红线） | 发射策略静态固定为乱序 Tomasulo + 按序 ROB 退休，无运行期模式切换电路 |
| **禁止非融合/融合单遍 `VFMA`** | `US9696964B2`（`2035-08-27` 解锁） | 2026 基线下仅开放双遍链式 `VMLA.F32` / `VMLS.F32`；融合 `VFMA.F32` 编码由译码器硬件隔离至 `MODE_UND` |
| **分支预测与乱序调度基线** | 1967 Tomasulo / 1985 Smith-Pleszkun / 1993 McFarling `gshare` | 100% 采用满 30~59 年经典教科书公有领域结构，零 TAGE 或感知机受限电路 |

---

## 2. 乱序双发射超标量管线（Tomasulo RAT + 16 项双退休 ROB）

```mermaid
flowchart LR
    subgraph FE["1. 双宽取指与预测 (IF)"]
        BPU["McFarling gshare PHT<br/>+ BTB 目标缓冲"] --> IFETCH["64-bit 取指 + I-TLB/I$<br/>(跨页自动触发二级 PTW)"]
    end

    subgraph ID_RN["2. 双路译码与 Tomasulo 重命名 (ID/RN)"]
        IFETCH --> DEC["双路 A32 / T32 译码器<br/>(PATENT_EPOCH 门控)"]
        DEC --> RAT["三域重命名表<br/>GPR RAT + 32-reg VRAT + FRAT"]
    end

    subgraph OOO["3. 乱序发射与 4 并发执行管道 (IS/EX)"]
        RAT --> ROB["16 项环形 ROB<br/>(操作数捕获 + CDB 监听)"]
        ROB --> P0["Pipe 0 (CDB0)<br/>乱序整数/分支 ALU 0"]
        ROB --> P1["Pipe 1 (CDB1)<br/>乱序整数 ALU 1"]
        ROB --> P2["Pipe 2 (CDB2)<br/>32/64b MUL/DIV + VFPv3-D16"]
        ROB --> P3["Pipe 3 (LSU)<br/>按序提交访存 + 8项 ASID TLB<br/>+ 二级硬件 VMSAv7 PTW"]
        P0 & P1 & P2 -->|"3× CDB 乱序广播唤醒"| ROB
    end

    subgraph CM["4. 双宽按序退休 (CM)"]
        ROB & P3 --> RET["每拍最多 2 条按序退休<br/>更新架构 GPR/VFP/CPSR<br/>精确异常/误预测冲刷"]
    end
```

- **乱序发射与 CDB 广播唤醒**：每拍乱序唤醒扫描器从 ROB 中挑选最多两条源操作数已就绪（`qj_v == 0 && qk_v == 0 && qa_v == 0 && qf_v == 0`）的年轻指令同时送入 `Pipe 0`、`Pipe 1` 与 `Pipe 2`，即使 `rob_head` 正等待长延迟访存或乘除，后续无关算术指令仍可提前跨拍乱序执行并通过三路公共数据总线（`CDB0`/`CDB1`/`CDB2`）唤醒下游依赖指令（统计于 `perf_ooo_execs`）。
- **精确异常（Precise Exceptions）**：所有架构寄存器堆（8 模式分组 GPR、`vfp_s[0:31]`、`CPSR`）及外部存储写仅在 `rob_head`（及无异常时的 `rob_head + 1`）按序退休时提交；一旦发生分支误预测、Data Abort、Prefetch Abort 或 `FPEXC.EN=0` 陷阱，ROB 与三域 `RAT`/`VRAT`/`FRAT` 单拍冲刷回精确架构态。

---

## 3. 8 特权模式程序员模型与 32 寄存器 `VFPv3-D16` 浮点引擎

### 3.1 8 种特权模式

在 `Radix-RT4` 的 7 种模式（`USR` `0x10`、`FIQ` `0x11`、`IRQ` `0x12`、`SVC` `0x13`、`ABT` `0x17`、`UND` `0x1B`、`SYS` `0x1F`）基础上，`Radix-Max9` 额外实现：
- **Monitor 模式（`MODE_MON = 5'b10110 / 0x16`）**：拥有独立 `SP_mon`、`LR_mon`、`SPSR_mon` 与 CP15 `SCR` 寄存器，支持通过初代 `SMC #imm`（已失效专利基线）进出安全监控态。

### 3.2 `VFPv3-D16` 硬件浮点与惰性上下文切换（Lazy FPU Switching）

- **寄存器堆**：32 个独立 32 位 IEEE-754 单精度寄存器 `S0–S31`（映射为 `D0–D15`），加浮点状态控制寄存器 `FPSCR`、浮点异常控制寄存器 **`FPEXC`** 及标识寄存器 `FPSID`/`MVFR0`/`MVFR1`。
- **支持指令**：`VADD.F32`, `VSUB.F32`, `VMUL.F32`, `VMLA.F32`, `VMLS.F32`, `VCMP.F32` (含与 `#0.0` 比较), `VMOV` (GPR↔S 互传), `VMRS` / `VMSR` (`FPSCR` / `FPEXC`, 含 `VMRS APSR_nzcv, FPSCR`), `VLDR.32` / `VSTR.32`, 以及批量上下文存取 **`VLDMIA`/`VSTMIA`/`VSTMDB`/`VPUSH`/`VPOP`**（`linux_soc` 核心默认全开）。
- **Linux 内核惰性浮点切换闭环**：进程切换时内核将 `FPEXC.EN` (`bit[30]`) 置 `0` 而无需每次保存/恢复 32 个浮点寄存器；当新用户进程首次执行任意 VFP 指令时，硬件精确同步陷入 `MODE_UND (+0x04)`，内核在 `und_handler` 中置位 `FPEXC.EN = 1`、用 `VSTMIA`/`VLDMIA` 按需切换浮点栈帧并返回原指令无缝重执行。

---

## 4. CP15 系统控制与 `VMSAv7` 二级硬件 MMU 寄存器手册

`cores/radix-max9/linux_soc/rtl/max9_core.sv` 完整实现了引导主线 ARMv7-A Linux 内核所需的全套 CP15 寄存器与维护指令：

| CP15 寄存器 / 指令 | `(opc1, CRn, CRm, opc2)` | 权限 | 值 / 功能说明 |
| :--- | :---: | :---: | :--- |
| **`MIDR`** | `(0, c0, c0, 0)` | Priv RO | **`0x4C0F_C092`**（`Implementer = 0x4C 'L'`, `Arch = 0xF` ARMv7, `PartNum = 0xC09` 匹配 Linux `__v7_proc_info`） |
| **`CTR`** | `(0, c0, c0, 1)` | Priv RO | `0x8333_C003`（ARMv7 格式，32B Cacheline / ERG / CWG，PIPT I$） |
| **`TCMTR` / `TLBTR` / `MPIDR`** | `(0, c0, c0, 2 / 3 / 5)` | Priv RO | `0x0` / `0x0` (统一 TLB) / `0xC000_0000` (单核 `CPU0`) |
| **`ID_PFR0/1`, `ID_MMFR0`** | `(0, c0, c1, 0 / 1 / 4)` | Priv RO | 报告 A32+T32、Security 扩展与 `VMSAv7` 虚拟内存特性 |
| **`CCSIDR` / `CLIDR` / `CSSELR`** | `(1,c0,c0,0/1)`, `(2,c0,c0,0)` | Priv R/W | L1 I$/D$ 层级几何枚举（供 Linux `zImage` 解压与 `v7_flush_dcache_all` 使用） |
| **`SCTLR`** | `(0, c1, c0, 0)` | Priv R/W | `[0] M` (MMU 使能), `[2] C` (D$ 使能), `[11] Z` (分支预测), `[12] I` (I$ 使能), `[13] V` (`0xFFFF_0000` 高端向量), `[30] TE` (Thumb 异常入口) |
| **`ACTLR` / `CPACR`** | `(0, c1, c0, 1 / 2)` | Priv R/W | `ACTLR.SMP` 位；`CPACR[23:20]` 控制特权/用户态 CP10/CP11 (`VFPv3`) 访问权限 |
| **`TTBR0` / `TTBR1`** | `(0, c2, c0, 0 / 1)` | Priv R/W | 用户进程低地址一级页表物理基址 / 内核高地址一级页表物理基址 |
| **`TTBCR`** | `(0, c2, c0, 2)` | Priv R/W | **`[2:0] N (0..7)`**：当 `N > 0` 且 `VA[31 : 32-N] == 0` 时硬件选用 `TTBR0`，否则选用 **`TTBR1`**（如 Linux 标准 `N=1`/`N=2` 内核 `0xC000_0000` 切分）；含 `[4] PD0`、`[5] PD1` |
| **`DACR`** | `(0, c3, c0, 0)` | Priv R/W | 16 个域（`D0..D15`）2-bit 权限控制（`00` No Access、`01` Client 检查 PTE AP、`11` Manager 跳过 AP 检查） |
| **`DFSR` / `IFSR`** | `(0, c5, c0, 0 / 1)` | Priv R/W | 数据 / 取指中止状态码（含 `[11] WnR`、`[7:4] Domain`、标准 `VMSAv7` 短描述符 `FS[10,3:0]`：`0x05`/`0x07` Translation Fault，`0x09`/`0x0B` Domain Fault，`0x0D`/`0x0F` Permission Fault） |
| **`DFAR` / `IFAR`** | `(0, c6, c0, 0 / 2)` | Priv R/W | 触发 Data Abort 或 Prefetch Abort 的精确 32 位虚拟地址 |
| **`c7` 缓存与分支维护** | `(0, c7, c5/c10/c14, *)` | Priv WO | `ICIALLU`, `ICIMVAU`, `BPIALL`, `DCCMVAC`, `DCCIMVAC` 及 CP15 `ISB`/`DSB`/`DMB` |
| **`c8` TLB 定点与全局维护** | `(0, c8, c3/5/6/7, 0/1/2)` | Priv WO | `TLBIALL`（全刷）、**`TLBIMVA`**（按虚拟页精准失效）、**`TLBIASID`**（仅失效匹配 `ASID` 且 `nG == 1` 的非全局用户页） |
| **`VBAR`** | `(0, c12, c0, 0)` | Priv R/W | `[31:5]` 异常向量表虚拟基址重定位（`SCTLR.V == 0` 时生效，如重定位至 `0xC000_0000`） |
| **`CONTEXTIDR`** | `(0, c13, c0, 1)` | Priv R/W | `[7:0] ASID`：8 位进程地址空间标识，直接参与 8 项硬件 TLB 标签比对 |
| **`TPIDRURW` / `TPIDRURO` / `TPIDRPRW`** | `(0, c13, c0, 2 / 3 / 4)` | USR & Priv | 硬件线程本地存储（TLS）指针寄存器：`MODE_USR` 可直读 `TPIDRURO`（原生加速 glibc `__aeabi_read_tp`）并读写 `TPIDRURW` |

---

## 5. 二级硬件页表遍历器（PTW）、`COW` 与惰性浮点切换

```mermaid
sequenceDiagram
    participant CPU as Radix-Max9 ROB/LSU
    participant TLB as 8-Entry Unified ASID TLB
    participant PTW as 2-Level Hardware PTW
    participant DDR as Physical RAM / S_AXI_HP0 DDR3

    CPU->>TLB: 虚拟地址 VA + 当前 ASID + R/W + Priv/User
    alt TLB Hit & 权限通过
        TLB-->>CPU: 0-Wait 单拍输出物理地址 PA
    else TLB Miss
        TLB->>PTW: 选择 TTBR0 或 TTBR1 (依据 TTBCR.N)
        PTW->>DDR: 读取一级描述符 L1[VA[31:20]]
        alt L1[1:0] == 2'b10 (1MB Section)
            DDR-->>TLB: 填入 1MB Section TLB 项 (含 Domain, AP, XN, nG)
        else L1[1:0] == 2'b01 (Page Table -> 4KB Small Page)
            PTW->>DDR: 读取二级描述符 L2[VA[19:12]]
            DDR-->>TLB: 填入 4KB Small Page TLB 项
        else L1/L2[1:0] == 2'b00 (Unmapped)
            PTW-->>CPU: 精确触发 Translation Fault (FS=0x05/0x07) -> Demand Paging
        end
    else 写只读共享页 (AP 只读违例)
        TLB-->>CPU: 精确触发 Page Permission Fault (DFSR=0x80F/0x81F, DFAR=VA)
        Note over CPU,DDR: 内核拷贝 4KB 至新物理页 -> 更新 L2 PTE 为 RW -> TLBIMVA -> SUBS PC,LR,#8 / RFEIA 重执行 STR!
    end
```

---

## 6. 硬件顶层接口与 Zynq `S_AXI_HP0` 64MB DDR3 Linux SoC

### 6.1 双交付顶层选型指南

1. **紧耦合零等待单核形态（[`rtl/radix_max9_core.sv`](../rtl/radix_max9_core.sv) + [`rtl/max9_soc.sv`](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC/blob/main/cores/radix-max9/rtl/max9_soc.sv)）**：
   - 采用零等待物理双字指令总线（`ibus_paddr`, `ibus_rdata0`, `ibus_rdata1`）与组合读地址数据总线（`dbus_rpaddr`, `dbus_rdata`, `dbus_req`, `dbus_we`, `dbus_be[3:0]`, `dbus_paddr`, `dbus_wdata`），适合片上 BRAM/LUTRAM 高吞吐微基准与单芯片嵌入式部署。
2. **多周期总线握手与 Zynq DDR3 Linux SoC 形态（[`linux_soc/rtl/max9_zynq_linux_soc.sv`](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC/blob/main/cores/radix-max9/linux_soc/rtl/max9_zynq_linux_soc.sv)）**：
   - 核心扩展 `ibus_req`/`ibus_ready` 与 `dbus_req`/`dbus_ready` 握手，直接桥接 **Zynq-7020 PS7 的 64-bit AXI3 `S_AXI_HP0` 高性能从端口**，物理地址映射如下：

| 物理地址空间 | Linux 高半区虚拟映射 | 容量 / 接口 | 外设与硬件保护说明 |
| :---: | :---: | :---: | :--- |
| `0x1000_0000 .. 0x13FF_FFFF` | `0xC000_0000 .. 0xC3FF_FFFF` | **64 MB** (`64-bit AXI3`) | Zynq PS DDR3 专属物理窗口（桥接层硬件强制钳位 `[31:26] = 6'b000100`，100% 物理隔离保护 PS 端其余内存；含 64-bit 取指保持行缓冲与写穿透自动失效） |
| `0xF000_0000 .. 0xF000_0FFF` | `0xFF00_0000 .. 0xFF00_0FFF` | `4 KB` (`MMIO32`) | **16550A 兼容串口 (`ns16550a`, `reg-shift = <2>`, `ttyS0`, `IRQ #1`)** |
| `0xF000_1000 .. 0xF000_1FFF` | `0xFF00_1000 .. 0xFF00_1FFF` | `4 KB` (`MMIO32`) | **64-bit 单调 `clocksource` + 周期自动重载节拍定时器 (`clockevents`, `IRQ #0`)** |
| `0xF000_2000 .. 0xF000_2FFF` | `0xFF00_2000 .. 0xFF00_2FFF` | `4 KB` (`MMIO32`) | **单核轻量中断控制器 (`legv7,max9-intc`)**：`+0x00 RAW`, `+0x04 ENABLE`, `+0x08 MASKED`, `+0x0C CLAIM`, `+0x10 SOFTIRQ` |
| `0xF000_3000 .. 0xF000_3FFF` | `0xFF00_3000 .. 0xFF00_3FFF` | `4 KB` (`MMIO32`) | 启动阶段追踪与 **6 路 32 位硬件 PMU 镜像**（`Cycles`/`InstRet`/`DualRetires`/`OoOExecs`/`PTWWalks`/`BPHits`） |

---

## 7. 主线 Linux 内核设备树（DTB）与软件引导指南

随包提供的 [`linux_soc/dts/legv7_max9_zynq.dts`](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC/blob/main/cores/radix-max9/linux_soc/dts/legv7_max9_zynq.dts) 与 [`linux_soc/fpga/create_max9_zynq_bd.tcl`](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC/blob/main/cores/radix-max9/linux_soc/fpga/create_max9_zynq_bd.tcl) 可直接用于 Vivado IP Integrator 工程构建与主线 Linux (`ARCH=arm`) 引导：

1. **Vivado Block Design 一键构建**：在 Vivado Tcl 控制台执行 `source linux_soc/fpga/create_max9_zynq_bd.tcl`，自动例化 Zynq `processing_system7_0`（开启 `50 MHz FCLK_CLK0` 与 64-bit `S_AXI_HP0`）并挂载 `max9_zynq_soc_wrapper`。
2. **内存加载流程**：Zynq PS 端（或 `xsdb` JTAG `dow -data`）将编译好的 `ARCH=arm` 内核镜像加载至物理 DDR3 `0x1000_8000`、DTB 加载至 `0x13F0_0000`、在 `0x1000_0000` 放置 3 条指令启动跳板（设置 `r0=0, r1=0xFFFFFFFF, r2=0x13F00000` 跳转 `0x1000_8000`），释放 `FCLK_RESET0_N` 即可从 `PL UART (ttyS0)` 输出控制台。

---

## 8. Mizar Z7 物理硅片、QEMU 锁步与 Linux VMM 验收实测数据

| 验收维度 | 测试套件 / 平台 | 实测量化结果 |
| :--- | :--- | :--- |
| **Mizar Z7 (`xc7z020clg400-2`) 物理硅片** | 单核双发射乱序硬件算子 + 二级页表 + `VFPv3` 实板 JTAG (`0x23`) 回读 | **`51,549 / 53,200` Slice LUT (`96.90%`)**, `10,023` FF (`9.42%`), `12` DSP, **`WNS = +18.011 ns`**, `0xA909CAFE` **PASS**, `VA->PA = 0xABCD1234` (`3` 次 PTW), `VFP S1 = 0x40B40000`, **实板算子持续 `1.918 IPC`** (`170` 对双退休, `33` 次乱序旁路) |
| **官方 QEMU 11.1.0 (`cortex-a9`) 锁步** | `max9_a_mmu`（开启 `SCTLR.M=1` 跳入 `0xC000_0000` 高半区 + 二级 4KB 页 + `VFPv3` 虚存访存 + 只读页 `COW` 重执行 + L2 缺页按需调页 + `DACR` Manager 越权） | **227 / 227 步全程零 PC 偏离**，初始化栈后连续 223 步 16 GPR + 16 VFP 寄存器 **100.000% 逐位吻合**（`DFSR = 0x0000081F`, `DFAR = 0xC0101004` 完全相等） |
| **Zynq `S_AXI_HP0` DDR3 Linux VMM 验收** | `tb_max9_zynq_linux`（物理 `0x1000_0000` `head.S` -> `TTBR0/TTBR1` `0xC000_0000` 高半区 -> `MODE_USR` `0x0040_0000` `/init` `ASID=0x2A` -> `SVC` `ttyS0` 输出 -> 4KB `COW` -> `FPEXC.EN=0` 惰性 VFP -> 14 次抢占 IRQ 原子锁压测） | **ALL PASS (`0x4C4E5839 'LNX9'`, `StageMask = 0xFF`)**：记录 `4,737` 对双宽退休、`7,230` 次乱序旁路、`8` 次二级 PTW、`4,607` 次 `gshare` 命中，`64` 轮抢占式 `LDREX/STREX` 累加 `448` 零丢锁 |

---

*Copyright © 2026 Leg RISC Open Source Project Working Group. Licensed under Apache-2.0.*
