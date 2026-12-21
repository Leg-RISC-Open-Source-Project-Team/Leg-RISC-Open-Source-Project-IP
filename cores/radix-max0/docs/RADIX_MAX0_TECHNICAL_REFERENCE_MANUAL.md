# Radix-Max0（1–4 核硬件缓存一致 SMP 集群）技术参考手册（TRM）

> **工作组**：`Leg RISC Open Source Project`  
> **架构代际**：`Leg v6` / `Legv6Max`（`ARM11 MPCore` 形态，基于 `Leg v7` 向下兼容微架构设计）  
> **核心模块**：`radix_max0_core.sv` · `radix_max0_a32_decoder.sv` · `radix_max0_cluster.sv`  
> **版本标签**：`Leg2026-9`（`Apache-2.0`）

---

## 1. 架构概览

`Radix-Max0` 是面向多核对称多处理（SMP）场景构建的 1~4 核缓存一致应用处理器集群。依托 `Leg v7` 对 `v6K` 的天然向下兼容性，`Radix-Max0` 既完整复现了经典 `ARM11 MPCore` 私有内存区（`CBAR / PERIPHBASE = 0x1F00_0000`：集成 `LegSCU` 侦听控制单元、`LegDIC` 分布式中断控制器、每核私有定时器与全局 64-bit 定时器），又原生支持 `A32`/`T16`/`T32` 互通、2 级硬件 `VMSAv6/v7` MMU 页表遍历与 32 寄存器硬件 VFP 单精度浮点运算（可直接运行 `arm-none-eabi-gcc -mcpu=mpcore -mfpu=vfp` 与 `Leg v7` 二进制代码）。

```mermaid
flowchart TD
    subgraph CLUSTER["Radix-Max0 Coherent SMP Cluster (1..4 Cores)"]
        CPU0["Radix-Max0 Core 0<br/>MMU/TLB + 64-Line L1 D$ + VFP"]
        CPU1["Radix-Max0 Core 1<br/>MMU/TLB + 64-Line L1 D$ + VFP"]
        CPU2["Radix-Max0 Core 2<br/>MMU/TLB + 64-Line L1 D$ + VFP"]
        CPU3["Radix-Max0 Core 3<br/>MMU/TLB + 64-Line L1 D$ + VFP"]
    end
    CPU0 & CPU1 & CPU2 & CPU3 <--> PMR["Private Memory Region @ PERIPHBASE (0x1F00_0000)<br/>+0x0000 LegSCU (1-Cycle Write-Snoop Broadcaster + Global Excl Monitor)<br/>+0x0100/+0x1000 LegDIC (3D SGI 0..15 + PPI #29 + SPI 32..63)<br/>+0x0200 Global 64b Timer · +0x0600 Banked Private Timers"]
    PMR <--> MEM["4-Bank Pure-LUTRAM Coherent Shared RAM (0x2000_0000) & Boot ROM"]
```

---

## 2. CP15 系统控制与私有内存区（`PERIPHBASE = 0x1F00_0000`）

- **`MIDR` (`MRC p15, 0, Rd, c0, c0, 0`)**：`0x4C0F_B024`（`Radix-Max0`）；
- **`MPIDR` (`MRC p15, 0, Rd, c0, c0, 5`)**：`[1:0]` 返回当前物理核心号 `0..3`，`[9:8]` 返回 `NUM_CORES - 1`；
- **`CBAR` (`MRC p15, 4, Rd, c15, c0, 0`)**：返回私有内存区物理基址 `PERIPHBASE`（默认 `0x1F00_0000`）；
- **`ACTLR.SMP` (`c1, c0, 1` bit `[6]`) + `SCTLR.C` (`c1, c0, 0` bit `[2]`)**：置位后该核心加入 `LegSCU` 硬件缓存一致性域（`SCU_CONFIG[7:4]` 实时反映 `0xF`）。

| `PERIPHBASE` 偏移 | 模块 | 关键寄存器与硬件行为 |
| :--- | :--- | :--- |
| `+0x0000` | **`LegSCU`** | `+0x00` `SCU_CTRL`（开启跨核写侦听广播）、`+0x04` `SCU_CONFIG`（4 核 SMP 全开启时读回 `0x0000_00F3`）、`+0x08` `SCU_CPU_PWR`（释放从核 `1..3` 复位）、`+0x0C` `SCU_INV_ALL`、`+0x10` `SCU_SNOOP_CNT` |
| `+0x0100` | **`LegDIC` CPU 接口（按核分体）** | `+0x00` `ICCICR`、`+0x04` `ICCPMR`、`+0x0C` `ICCIAR`（返回 `{src_cpu[12:10], int_id[9:0]}` 并自动清对应源挂起位）、`+0x10` `ICCEOIR` |
| `+0x0200` | **64-bit 全局定时器** | `+0x00/+0x04` `GTIMER_CNT_LO/HI`、`+0x08` `GTIMER_CTRL` |
| `+0x0600` | **每核私有定时器（按核分体）** | `+0x00` `PTIMER_LOAD`、`+0x04` `PTIMER_COUNT`、`+0x08` `PTIMER_CTRL`、`+0x0C` `PTIMER_ISR`（触发本核 **`PPI #29`**） |
| `+0x1000 .. +0x1F00` | **`LegDIC` 分发器** | `+0x1000` `ICDDCR`、`+0x1100` `ICDISER0`（按核分体 `SGI 0..15` + `PPI 29`）、`+0x1104` `ICDISER1`（共享 `SPI 32..63`）、**`+0x1F00` `ICDSGIR`**（`Target_CPU × Source_CPU × SGI_ID` 三维无合并核间中断矩阵，支持列表定向、除己全核广播 `filter=01` 与自触发） |

---

## 3. 4 核 `Radix-Max0` 一致性 SMP 仿真验收数据（`-mcpu=mpcore -mfpu=vfp -O2`）

| 验收项目 | 实测硬件读回指标 | 结果 |
| :--- | :--- | :---: |
| **CP15 `MIDR` / `CBAR` / `SCU_CONFIG`** | `MIDR = 0x4C0FB024` · `CBAR = 0x1F000000` · `SCU_CFG = 0x000000F3` | **PASS** |
| **`LegDIC` 广播 `SGI #3` 与三核并发回复 `SGI #5`** | `CPU0` 完整收到 `3/3` 次独立源核 `SGI #5`（零合并丢失）；4 核私有定时器 `PPI #29` 触发 `4/4` 次 | **PASS** |
| **`LegSCU` 跨核 L1 D-Cache 硬件侦听失效** | `CPU0` 预热 4KB 映射虚址 `0x8000_0000` 后 `CPU2` 改写为 `0x5C00C0DE`，`LegSCU` 触发 **1,298 次广播 / 1,813 次跨核缓存行侦听作废**，`CPU0` 零陈旧读回 `0x5C00C0DE`（`L1 D$ Hits = 184`） | **PASS** |
| **二级 `VMSAv6/v7` MMU + 4 核 `LDREX`/`STREX`** | 4 核完成 `15` 次 1MB Section / 4KB Small Page 硬件页表遍历；4 核并发原子累加 `1200 / 1200` | **PASS** |
| **4 核并行硬件 VFP 单精度浮点点积** | 4 核分片并行归约 `0x44978000` (`1212.0f`) == 单核黄金参考 `0x44978000` | **PASS** |
| **4 核集群聚合吞吐率** | `25,819 inst / 9,543 cyc`（`C0=9440, C1=5470, C2=5458, C3=5451`）= **`2.706 Cluster IPC`** | **PASS** |
