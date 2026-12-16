# LegFabric-MC 多核互联 IP 与 Radix-Embedded3 2–4 核集群技术参考手册（TRM）

> **工作组**：`Leg RISC Open Source Project`  
> **IP 代号**：`LegFabric-MC`（`leg_fabric_mc.sv` · `radix_embedded3_mc_cluster.sv`）  
> **版本标签**：`Leg2026-9`（`Apache-2.0`，100% 原生净室厂商中立 SystemVerilog-2012）

---

## 1. 架构定位

`LegFabric-MC` 是面向 `Leg Radix` 微控制器与嵌入式实时处理器家族设计的**原生净室参数化多核一致性共享存储互联 IP**（支持 `NUM_CORES = 2..8` 核配置），已在 **2 核、3 核、4 核 `Radix-Embedded3`** 以及**双核 `Radix-Embedded0Plus`（M0+）**集群上完成全闭环验证：

- **零等待并行哈佛取指**：每颗核心拥有独立 64-bit 跨字对齐指令读取通道，无取指争用停顿；
- **4 体字交织共享一致性 SRAM（4-Bank Word-Interleaved Coherent SRAM）**：按 `addr[3:2]` 划分为 4 个独立单写多读分布式 LUTRAM 存储体，每体配备独立轮转（Round-Robin）公平写仲裁器与同拍跨核写后读字节前递（Cross-Core Write-to-Read Forwarding），最高支持 **4 核同拍并发写入不同存储体零停顿**；
- **全局硬件独占监视器（`LegGlobalExclMonitor`）**：集中跟踪 `0..NUM_CORES-1` 的 `LDREX` 物理字预约地址，任何核心成功提交 `STREX` 或普通 `STR` 命中同一物理字时，单周期自动作废其余所有核心在该地址上的预约；
- **32 路硬件原子自旋锁（Hardware Test-and-Set Spinlocks）**：映射于 `0x5000_0100..0x5000_017C`，读返回 `1` 代表原子抢锁成功、返回 `0` 代表已被占用，写任意值释放锁，内置同拍多核抢锁轮转裁决；
- **核间门铃中断矩阵（IPI Doorbell Matrix）与 RPC 邮箱**：支持单核定向唤醒与全核广播 IPI（直连各核 `LegVIC IRQ0`），配合 32 字核间通信邮箱（`IPC_MBOX`）与从核复位释放控制器（`CORE_BOOT_ENABLE`）。

---

## 2. 系统地址空间与寄存器映射

```mermaid
flowchart LR
    C0["Core 0 (BSP)<br/>Radix-Embedded3 / M0+"] & C1["Core 1"] & C2["Core 2"] & C3["Core 3"] <--> XBAR["LegFabric-MC<br/>4-Bank RR Crossbar + Forwarding"]
    XBAR --> ROM["0x0000_0000<br/>Multi-Port Program ROM"]
    XBAR --> SRAM["0x2000_0000<br/>4-Bank Interleaved Shared SRAM"]
    XBAR --> EXMON["Global Exclusive Monitor<br/>(Cross-Core LDREX / STREX)"]
    XBAR --> SYNC["0x5000_0000<br/>CORE_ID · BOOT · 32 Spinlocks · IPI · IPC Mbox"]
```

| 物理地址区间 | 模块 | 访问属性与硬件语义 |
| :--- | :--- | :--- |
| `0x0000_0000 .. 0x0000_3FFF` | 共享程序 ROM | 多端口零等待只读取指与常量读取 |
| `0x2000_0000 .. 0x2000_7FFF` | 4 体交织共享 SRAM | `Bank = addr[3:2]`；零等待多核并发读，每体独立 Round-Robin 写仲裁与同拍字节前递 |
| `0x4000_0000 .. 0x4000_007F` | `SYS_MBOX[0..31]` | 系统测试与 JTAG `BSCANE2` 实时遥测结果寄存器窗 |
| `0x5000_0000` | `FAB_CORE_ID` (`RO`) | **按核硬件分体（Banked）**：Core `c` 读取恒返回 `c`（`0 .. NUM_CORES-1`） |
| `0x5000_0004` | `FAB_NUM_CORES` (`RO`) | 返回当前实例化的物理核心总数 `NUM_CORES` |
| `0x5000_0008` | `FAB_BOOT_ENABLE` (`R/W`) | 复位时仅 `bit[0]=1`（Core 0 启动）；Core 0 置位 `bit[c]=1` 释放从核 `c` 启动 |
| `0x5000_0010 / 0x5000_0014` | `BOOT_ENTRY` / `BOOT_ARG` | 从核引导跳转入口提示与共享启动参数寄存器 |
| `0x5000_0030 / 0x5000_0034` | `GLOBAL_CYCLE_LO/HI` (`RO`) | 64-bit 全局同步壁钟周期计数器 |
| `0x5000_0100 + 4*k` (`k=0..31`) | `FAB_SPINLOCK[k]` (`R/W`) | **原子读抢锁**（`1`=成功获取，`0`=争用失败）；**写任意值释放锁** |
| `0x5000_0180` | `SPINLOCK_BITMAP` (`RO`) | 32 把硬件自旋锁当前占用位图 |
| `0x5000_0200` | `FAB_IPI_SEND` (`WO`) | 写 `bit[c]=1` 向目标核心 `c` 触发核间中断（IPI -> `IRQ0`） |
| `0x5000_0204 / 0x5000_0208` | `IPI_CLEAR` / `IPI_PENDING` | 清除本核 IPI 挂起位 / 查询全集群 IPI 挂起掩码 |
| `0x5000_0300 .. 0x5000_037C` | `FAB_IPC_MBOX[0..31]` | 每核 4 字（命令/参数/返回值/状态）低延迟 RPC 邮箱 |

---

## 3. `Radix-Embedded3` 2 核 / 3 核 / 4 核动态调用实测成绩（Vivado XSIM）

同一份 `arm-none-eabi-gcc -mcpu=cortex-m3 -mthumb -O2` 编译的多核 C 固件通过读取 `FAB_NUM_CORES` 动态适配 2 核、3 核、4 核拓扑，实测数据如下：

| 集群规模 | 在线掩码 | 硬件自旋锁压测 (`N×400`) | 全局 `LDREX`/`STREX` 压测 (`N×1200`) | 跨核 `STREX` 冲突重试 | 512 点并行归约校验 | 总退休指令 / 周期 | **集群聚合 IPC** | 写仲裁停顿拍数 |
| :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **2 核 `Radix-Embedded3`** | `0x3` | `800 / 800` (0 丢数) | `2400 / 2400` | `797` 次 | `0x101FB680` (100% 匹配) | `61,527 / 38,230` | **`1.609 IPC`** | 仅 **`1` 拍** |
| **3 核 `Radix-Embedded3`** | `0x7` | `1200 / 1200` (0 丢数) | `3600 / 3600` | `2,393` 次 | `0x101FB680` (100% 匹配) | `93,490 / 38,231` | **`2.445 IPC`** | 仅 **`3` 拍** |
| **4 核 `Radix-Embedded3`** | `0xF` | `1600 / 1600` (0 丢数) | `4800 / 4800` | `4,783` 次 | `0x101FB680` (100% 匹配) | `126,087 / 38,233` | **`3.298 IPC`** | 仅 **`6` 拍** |

---

## 3.1 Mizar Z7（`xc7z020clg400-2`）4 核实板布局布线与 JTAG 签核

- **布局布线资源（Post-Route）**：`48,834 / 53,200` Slice LUTs（`91.79%`，含 `1,536` `RAM64M` 多端口一致性 LUTRAM）、`7,767 / 106,400` FFs（`7.30%`，`0` Latches）、`16 / 220` DSP48E1（`7.27%`，每核 4 颗）、`0` BRAM；
- **时序收敛（Signoff）**：`WNS = +17.831 ns`、`TNS = 0.000 ns`、`WHS = +0.054 ns`、`THS = 0.000 ns`；
- **JTAG `BSCANE2 USER4` 实板回读**（`fpga/mizar_z7/silicon_quad_e3_jtag_report.txt`）：`Magic = 0x4C464D43` (`'LFMC'`)、`Sig = 0x4D435041` (`'MCPA'`)、`Active Mask = 0xF`（4 核在线）、Spinlock `1600/1600`、全局 `LDREX/STREX` `4800/4800`（硬件拦截跨核冲突 `3,475` 次）、512 点并行归约 `0x101FB680 == 0x101FB680`、4 核实板累计退休 `3,009,090` 条指令、`Err = 0x00000000`。

---

## 4. 快速仿真与综合指南

```powershell
# Vivado XSIM 一键并行验证 2 核、3 核、4 核 Radix-Embedded3 集群
xvlog -sv -f cores/leg-fabric-mc/tb/filelist.f
xelab tb_e3_multicore -s sim_e3_mc
xsim sim_e3_mc -runall
```
