# Legv7 `Radix-RT4` 处理器 IP 核技术参考手册与集成指南
### *Radix-RT4 Technical Reference Manual (TRM) & Hard Real-Time SoC Integration Guide*

- **所属工作组**：Leg RISC Open Source Project (`Leg-RISC-Open-Source-Project-Team`)
- **处理器家族**：**`Leg Radix`**（`Radix-Embedded3` · `Radix-RT4` · `Radix-Max9`）
- **硬件仓库**：`Leg-RISC-Open-Source-Project-IP`（路径：`cores/radix-rt4/`）
- **上游架构规范**：`Leg-RISC-Open-Source-Project-ISA`（`Legv7Realtime` Profile）
- **文档与 RTL 版本**：**`Leg2026-7`**（`PATENT_EPOCH = 2026` 默认基线）
- **硬件开源许可**：Apache License 2.0（`SPDX-License-Identifier: Apache-2.0`）
- **多语言手册导航**：**简体中文（完整版）** · [**English Summary**](./RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.en.md) · [**日本語サマリー**](./RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.ja.md)

---

## 目录

1. [架构概述与净室专利合规基线](#1-架构概述与净室专利合规基线)
2. [顺序双发射超标量微架构与配对规则](#2-顺序双发射超标量微架构与配对规则)
3. [7 模式程序员模型与独立 `FIQ` 分组寄存器](#3-7-模式程序员模型与独立-fiq-分组寄存器)
4. [双指令集参考手册（`Legv7Realtime` A32 + T16/T32）](#4-双指令集参考手册legv7rt-a32--t16t32)
5. [CP15 系统控制与 8 区域 `PMSAv7` MPU 寄存器手册](#5-cp15-系统控制与-8-区域-pmsav7-mpu-寄存器手册)
6. [硬件顶层接口、`ITCM`/`DTCM` 总线与参考 SoC](#6-硬件顶层接口itcmdtcm-总线与参考-soc)
7. [跨指令集 RTOS（未修改版 FreeRTOS `ARM_CRx`）移植指南](#7-跨指令集-rtos未修改版-freertos-arm_crx移植指南)
8. [Mizar Z7 物理硅片实测与四关硬实体验收数据](#8-mizar-z7-物理硅片实测与四关硬实体验收数据)

---

## 1. 架构概述与净室专利合规基线

### 1.1 核心定位

**`Radix-RT4`** 是 **Leg RISC Open Source Project** **`Leg Radix`** 处理器家族中的 **32 位顺序双发射超标量硬实时（Hard Real-Time）处理器 IP 核**，实现上游 **`Legv7Realtime`** 指令集配置，原生兼容 `arm-none-eabi-gcc -mcpu=cortex-r4` 的 `-marm`（A32）与 `-mthumb`（T16/T32）混合链接（Interworking）固件及**未修改源码的主线 FreeRTOS-Kernel（`portable/GCC/ARM_CRx_No_GIC`）**。

与乱序推测应用核 `Radix-Max9` 不同，`Radix-RT4` 采用**严格顺序双发射 + 零等待紧耦合存储器（`ITCM` / `DTCM`）+ 独立分组 `FIQ` 寄存器堆**设计，彻底消除了缓存未命中抖动与乱序重排序带来的最坏执行时间（WCET）不确定性。

### 1.2 核心规格总览

| 规格维度 | `Radix-RT4` 实现指标 |
| :--- | :--- |
| **指令集配置** | `Legv7Realtime`：32 位 `A32` 与 16/32 位 `T16`/`T32` 双模态无缝切换（`CPSR.T` 实时翻转） |
| **超标量发射管线** | 64-bit 双字 `ITCM` 取指 + 双路并行 `A32`/`T32` 译码 + **双槽无冒险顺序并发发射（Slot 0 + Slot 1）** |
| **算术与实时 DSP** | 双整数 ALU（槽 0 含全功能桶形移位 + 32/64b MUL/MLA/MLS/UMULL/SMULL/SMULxy/SMLAxy + 硬件 `SDIV`/`UDIV` + `QADD`/`QSUB`/`QDADD`/`QDSUB` 饱和运算；槽 1 为轻量快速 ALU/分支单元） |
| **理论 / 实测性能** | 理论峰值 **`2.000 IPC`** · 实板算子核 **`1.602 IPC`** (`258/161`) · 官方 CoreMark **`3.9183 CM/MHz (A32)` / `3.7447 CM/MHz (T32)`** |
| **特权模式与异常** | 7 种运行模式（`USR`/`SYS`/`SVC`/`IRQ`/`FIQ`/`ABT`/`UND`），`FIQ` 独享 `R8_fiq–R14_fiq` 零压栈进入，支持 `SRS`/`RFE` 与 `LDM^`/`STM^` |
| **内存保护单元 (MPU)** | CP15 **8 区域 `PMSAv7` 硬件 MPU**：支持高编号优先级覆盖、`DRSR.SRD` 8 子区挖空、`XN` 禁执行 Prefetch Abort (`IFSR`/`IFAR`) 与精确 Data Abort (`DFSR`/`DFAR`) |
| **硬实时 `FIQ` 响应** | `ext_fiq` 拉高至向量 `0x0000_001C` 首条指令发射：**`Min = 1 拍`、`Max = 10 拍`、`Avg = 2.43 拍`（`10,511` 次高压实测）** |
| **Mizar Z7 硅片指标** | `xc7z020-2`：`22,002` Slice LUT (`41.36%`), `2,819` FF (`2.65%`), `10` DSP48E1，`WNS = +18.235 ns`，实板 JTAG `0xA704CAFE` PASS |

### 1.3 净室专利合规与微架构规避策略

- **零有效专利触碰**：严格规避原厂双核延迟周期锁步比较器（Delayed Dual-Core Lockstep）与 ECC 读-改-写重试流水线专有电路，也严格遵守 `US11194577B2`（2037 年到期红线）不实现运行期顺序/乱序动态切换，保持静态顺序双发射。
- **`PATENT_EPOCH = 2026` 静态门控**：对尚未过期的虚拟化（`HVC`/`ERET`，2032 年解锁）及 SIMD 交织编码由硬件译码器静态拦截并精确转入 `MODE_UND (+0x04)`。

---

## 2. 顺序双发射超标量微架构与配对规则

### 2.1 双发射数据通路

```mermaid
flowchart LR
    subgraph Fetch["64-bit ITCM 取指"]
        PC["PC 寄存器<br/>(A32/T32 双模态)"] --> ITCM["ITCM 64-bit 接口<br/>itcm_rdata0 / rdata1"]
        ITCM --> WALIGN["双槽指令提取器<br/>A32: 2×32b<br/>T32: T16+T16 / T16+T32 / T32+T16"]
    end

    subgraph Decode["双路并行译码与冒险检查"]
        WALIGN --> DEC0["槽 0 译码器<br/>(A32 + T32 + DSP)"]
        WALIGN --> DEC1["槽 1 译码器<br/>(A32 + T32)"]
        BANK["7 模式分组寄存器堆<br/>(含 R8_fiq-R14_fiq)"] --> DEC0 & DEC1
        DEC0 & DEC1 --> HAZ["超标量配对仲裁器<br/>can_dual_issue<br/>(RAW/WAW/标志位/MPU 检查)"]
    end

    subgraph Exec["双槽并发执行与零等待 DTCM"]
        HAZ --> ALU0["槽 0 主执行管线<br/>ALU0 + MUL/DIV + QALU"]
        HAZ --> LSU0["槽 0 零等待 DTCM LSU<br/>+ 8 区 PMSAv7 MPU<br/>+ Store-to-Load 旁路"]
        HAZ --> ALU1["槽 1 并发管线<br/>ALU1 + 条件标志前递 + 分支"]
    end

    ALU0 & LSU0 & ALU1 --> BANK
```

### 2.2 硬件双发射配对判定条件（`can_dual_issue`）

在每个 `RT_RUN` 时钟周期，当槽 0（`uop0`）与槽 1（`uop1`）同时满足以下无冲突条件时，硬件在**单拍内同时退休两条指令**并将 `perf_dual_issues` 计数器加 1：

| 约束维度 | 槽 0 (`uop0`) 允许范围 | 槽 1 (`uop1`) 允许范围 | 互锁与前递规则 |
| :--- | :--- | :--- | :--- |
| **指令宽度组合** | A32 (`32b`)，或 T16 (`16b`)/T32 (`32b`) | A32 (`32b`)，或 `len0 + len1 <= 64 bits` 的任意 T16/T32 | 跨 64-bit 取指窗口尾部的半条 T32 自动推迟至下拍槽 0 |
| **功能单元分配** | `UOP_ALU`, `UOP_MOVT`, `UOP_BITFIELD`, `UOP_MISC`, `UOP_MUL`, `UOP_MULL`, `UOP_DIV`, 或无 MPU 故障的 **`UOP_LOAD` / `UOP_STORE`** | `UOP_ALU`, `UOP_MOVT`, `UOP_BITFIELD`, `UOP_MISC`, 或 **`UOP_BRANCH` / `UOP_BX`** | 槽 0 若为跳转分支、`IT`、系统特权指令、CP15 或多拍 `LDM/STM/LDRD/STRD`，则串行单发 |
| **数据相关性 (RAW/WAW)** | 写目的寄存器 `Rd0`（及基址回写 `Rn0` / `RdHi0`） | 源寄存器 `{Rn1, Rm1, Ra1}` 与目的 `Rd1` 均不命中槽 0 写集，且均不写 `R15 (PC)` | 严格消除 RAW 与 WAW 冲突；槽 0 若触发 MPU Data Abort 则自动取消槽 1，保证精确异常边界 |
| **标志位前递与粘滞 `Q`** | 可更新 `NZCV` 或置位粘滞 `CPSR.Q` | 支持同拍条件执行与进位链 | 槽 0 的新标志组合前递驱动槽 1，且粘滞饱和位按 `cpsr_q | s0_q | s1_q` 累积不丢失 |

---

## 3. 7 模式程序员模型与独立 `FIQ` 分组寄存器

`Radix-RT4` 完整实现经典实时架构的 **7 种处理器模式** 与 **37 个物理 32 位寄存器**（31 个通用/分组寄存器 + 6 个状态寄存器）：

| 模式名称 | `CPSR.M[4:0]` | 特权级 | 独立私有分组寄存器 | 典型用途 |
| :--- | :---: | :---: | :--- | :--- |
| **User (`MODE_USR`)** | `5'b10000` (`0x10`) | 非特权 | 共用 `R0–R14` | 受 8 区 `PMSAv7` MPU 隔离的应用任务态 |
| **System (`MODE_SYS`)** | `5'b11111` (`0x1F`) | 特权 | 与 `USR` 共用 `R0–R14` | FreeRTOS `ARM_CRx_No_GIC` 特权任务运行态 |
| **Supervisor (`MODE_SVC`)** | `5'b10011` (`0x13`) | 特权 | `SP_svc`, `LR_svc`, `SPSR_svc` | 复位初始态、`SVC` 系统调用与 RTOS 内核调度态 |
| **IRQ (`MODE_IRQ`)** | `5'b10010` (`0x12`) | 特权 | `SP_irq`, `LR_irq`, `SPSR_irq` | 常规节拍与外设中断（入口向量 `0x0000_0018`） |
| **FIQ (`MODE_FIQ`)** | `5'b10001` (`0x11`) | 特权 | **`R8_fiq–R12_fiq`, `SP_fiq`, `LR_fiq`, `SPSR_fiq`** | **超低延迟硬实时快中断**（入口 `0x0000_001C`，5 个私有工作寄存器免出入栈） |
| **Abort (`MODE_ABT`)** | `5'b10111` (`0x17`) | 特权 | `SP_abt`, `LR_abt`, `SPSR_abt` | `PMSAv7` MPU 取指中止 (`0x0C`) 与数据中止 (`0x10`) |
| **Undefined (`MODE_UND`)** | `5'b11011` (`0x1B`) | 特权 | `SP_und`, `LR_und`, `SPSR_und` | 非法指令、`USR` 越权访问 CP15 或专利门控隔离陷阱 (`0x04`) |

---

## 4. 双指令集参考手册（`Legv7Realtime` A32 + T16/T32）

`Radix-RT4` 在 `A32`（`-marm`）与 `T16`/`T32`（`-mthumb`）两套编码下对称支持以下全部指令族：

| 指令类别 | 支持的指令集明细 |
| :--- | :--- |
| **整数与移位 ALU** | `ADD`/`ADC`/`SUB`/`SBC`/`RSB`/`RSC`、`AND`/`ORR`/`ORN` (T32)/`EOR`/`BIC`/`MVN`/`MOV`/`MOVW`/`MOVT`、`CMP`/`CMN`/`TST`/`TEQ`、全套立即数（含 `LSR #32`/`ASR #32`/`RRX`）与寄存器桶形移位 |
| **乘除与实时饱和 DSP** | `MUL`/`MLA`/`MLS`、64 位 `UMULL`/`SMULL`/`UMLAL`/`SMLAL`、16×16/32×16 半字 DSP 乘法 `SMULBB`/`SMULBT`/`SMULTB`/`SMULTT`/`SMLABB`../`SMULWB`/`SMULWT`/`SMLAWB`/`SMLAWT`/`SMLALxy`、饱和加减 **`QADD`/`QSUB`/`QDADD`/`QDSUB`**、硬件除法 **`SDIV`/`UDIV`** |
| **位域、扩展与字节反转** | `BFI`/`BFC`/`UBFX`/`SBFX`、`CLZ`、`RBIT`、`REV`/`REV16`/`REVSH`、带旋转扩展与累加 `UXTB`/`SXTB`/`UXTH`/`SXTH`/`UXTAB`/`SXTAB`/`UXTAH`/`SXTAH` |
| **单字 / 双字 / 批量访存** | `LDR`/`STR`（字/半字/有符号半字/字节/有符号字节，前后变址回写，`PLD` 预取提示）、双字 **`LDRD`/`STRD`**、批量 `LDMIA`/`LDMIB`/`LDMDA`/`LDMDB`/`STMIA`/`STMIB`/`STMDA`/`STMDB`/`PUSH`/`POP` |
| **特权异常与跨模式指令** | **`SRS` (`SRSIA`/`SRSDB`... 直写目标模式分组 `SP`)**、**`RFE` (`RFEIA`/`RFEDB`... 原子恢复 `PC`+`CPSR`)**、**`LDM ^` / `STM ^`**（用户态分组寄存器读写与带 `PC` 的 `CPSR <= SPSR` 返回）、`SVC`、`CPS`/`CPSIE`/`CPSID`、`MRS`/`MSR`（字节掩码 `c/x/s/f`） |
| **互通分支与同步屏障** | `B`/`BL`/`BX`/`BLX (imm & reg)`、`CBZ`/`CBNZ`、`TBB`/`TBH`、`IT` 谓词块、`LDREX`/`STREX`/`CLREX`、`DMB`/`DSB`/`ISB`（含 CP15 `c7` 屏障编码） |

---

## 5. CP15 系统控制与 8 区域 `PMSAv7` MPU 寄存器手册

通过 `MCR` / `MRC p15, <opc1>, Rt, <CRn>, <CRm>, <opc2>` 访问（仅特权模式可访问；`MODE_USR` 访问立即触发 `MODE_UND`）：

| CP15 寄存器 | `(opc1, CRn, CRm, opc2)` | 权限 | 复位值 / 格式 | 功能与位域定义 |
| :--- | :---: | :---: | :---: | :--- |
| **`MIDR`** | `(0, c0, c0, 0)` | RO | `0x4C0F_C140` | `Leg Radix-RT4` 处理器标识 |
| **`MPUIR`** | `(0, c0, c0, 4)` | RO | `0x0000_0800` | `[15:8] DREGION = 8`（指示硬件实现 8 个统一 `PMSAv7` MPU 保护区） |
| **`SCTLR`** | `(0, c1, c0, 0)` | R/W | `0x0000_0000` | `[0] M`：MPU 全局使能；`[17] BR`：特权背景区（Background Region）默认放行开关；`[13] V`：高端异常向量开关 |
| **`DFSR` / `IFSR`** | `(0, c5, c0, 0 / 1)` | R/W | `0x0000_0000` | 数据 / 取指故障状态：`[11] WnR`（1=写违例，0=读违例），`[3:0] FS`（`0xD` = Permission Fault，`0x0` = Background Fault） |
| **`DFAR` / `IFAR`** | `(0, c6, c0, 0 / 2)` | R/W | `0x0000_0000` | 精确锁存触发 Data Abort 或 `XN` Prefetch Abort 的 32 位虚拟/物理地址 |
| **`DRBAR`** | `(0, c6, c1, 0)` | R/W | `0x0000_0000` | 当前选中 MPU 区域（由 `RGNR` 指定）的基地址（按区域大小自然对齐） |
| **`DRSR`** | `(0, c6, c1, 2)` | R/W | `0x0000_0000` | `[15:8] SRD`（8 个等分 Sub-Region Disable 掩码位，置 `1` 挖空对应 1/8 子区）；`[5:1] RSIZE`（区域容量 $= 2^{\text{RSIZE}+1}$ Bytes，最小 32B `RSIZE=4`，最大 4GB `RSIZE=31`）；`[0] EN`（区域使能） |
| **`DRACR`** | `(0, c6, c1, 4)` | R/W | `0x0000_0000` | `[12] XN`（Execute-Never 禁执行位，命中时触发 `0x0C` Prefetch Abort）；`[10:8] AP[2:0]`（标准 ARMv7 访问权限编码：`000` 无权限、`001` 仅特权 RW、`010` 特权 RW/用户 RO、`011` 全 RW、`101` 仅特权 RO、`110` 全 RO） |
| **`RGNR`** | `(0, c6, c2, 0)` | R/W | `0x0000_0000` | `[2:0] REGION`：选择 `DRBAR`/`DRSR`/`DRACR` 当前操作的 MPU 区域编号 `0..7`（**硬件优先级：`Region 7 > Region 6 > ... > Region 0`**） |
| **`PMCR` / `PMCCNTR`** | `(0, c9, c12, 0)` / `(0, c9, c13, 0)` | R/W | 自由运行 | 32 位硬件精确周期计数器（`PMCR[2]` 写 `1` 复位清零，供 CoreMark 与 WCET 零开销计时） |

---

## 6. 硬件顶层接口、`ITCM`/`DTCM` 总线与参考 SoC

### 6.1 `radix_rt4_core` 端口信号表

| 信号名 | 方向 | 位宽 | 功能说明 |
| :--- | :---: | :---: | :--- |
| `clk` / `rst_n` | Input | `1` | 同步上升沿时钟 / 低电平有效复位 |
| `itcm_addr` | Output | `32` | 64-bit 取指字对齐地址 `{pc[31:2], 2'b00}` |
| `itcm_rdata0`, `itcm_rdata1` | Input | `32`×2 | 连续两个 32 位指令字（`[itcm_addr]` 与 `[itcm_addr + 4]`，零等待组合返回） |
| `dtcm_raddr` | Output | `32` | 零等待 `DTCM` 组合读字地址（单拍 `LDR` 立即返回） |
| `dtcm_rdata` | Input | `32` | 零等待 `DTCM` 32 位读数据（内部自带同字写后紧邻读四字节前递旁路） |
| `dtcm_req`, `dtcm_we`, `dtcm_be[3:0]` | Output | `1,1,4` | 时序寄存写/多拍读请求、写使能与字节掩码 |
| `dtcm_addr`, `dtcm_wdata` | Output | `32`×2 | 时序寄存字对齐写地址与按字节通道对齐的写数据 |
| `ext_fiq`, `ext_irq` | Input | `1`×2 | 外部高电平有效快中断（受 `CPSR.F` 屏蔽，优先级高于 `IRQ`）与常规中断（受 `CPSR.I` 屏蔽） |
| `dbg_pc`, `dbg_cpsr`, `dbg_r0..r3`, `dbg_dfsr`, `dbg_dfar` | Output | `32`×8 | 实时无侵入调试观测端口 |
| `perf_cycles`, `perf_instret`, `perf_dual_issues`, `perf_mpu_aborts` | Output | `32`×4 | 硬件总周期、总退休指令、**双发射指令对数**与 MPU 拦截异常计数器 |

---

## 7. 跨指令集 RTOS（未修改版 FreeRTOS `ARM_CRx`）移植指南

`Radix-RT4` 原生支持官方主线 **FreeRTOS-Kernel `portable/GCC/ARM_CRx_No_GIC`**（`port.c` + `portASM.S`）**零源码修改运行**，甚至可将内核编译为 `-marm` (`A32`)、应用任务编译为 `-mthumb` (`T32`) 混合链接：

1. **编译参数**：
   - 内核与移植层：`-mcpu=cortex-r4 -marm -mthumb-interwork -O2 -mno-unaligned-access`
   - 应用任务层：`-mcpu=cortex-r4 -mthumb -mthumb-interwork -O2 -mno-unaligned-access`
2. **中断与上下文切换向量绑定**：
   - `0x08 (SVC)` -> `FreeRTOS_SWI_Handler`（内部直接执行 `SRSDB sp!, #0x13` 与 `RFEIA sp!` 切换任务 `SPSR.T` 状态，自动在 A32 与 T32 任务间无缝跳转）；
   - `0x18 (IRQ)` -> `FreeRTOS_IRQ_Handler`；
   - `0x1C (FIQ)` -> 用户硬实时零抖动快中断服务程序（`FreeRTOS` 临界区仅屏蔽 `CPSR.I`，**绝不阻塞 `FIQ`**！）。

---

## 8. Mizar Z7 物理硅片实测与四关硬实体验收数据

| 验收关卡 | 核心测试内容 | 实测结果与硬件指标 |
| :--- | :--- | :--- |
| **Mizar Z7 (`xc7z020-2`) 物理硅片** | 单核 `ITCM`/`DTCM` 硬件双发射算子 + `FIQ` + `PMSAv7` MPU 实板 JTAG 回读 | **`22,002` Slice LUT (`41.36%`)**, `2,819` FF (`2.65%`), `10` DSP, `WNS +18.235 ns`, `0xA704CAFE` **PASS**, **算子持续 `1.602 IPC`** (`113` 对双发射) |
| **Gate 1：7 模式与嵌套 `FIQ` 烤机** | 7 模式分组寄存器校验 + 400 轮 `USR` A32/T32 下双 LFSR 随机异步嵌套抢占 | **PASS (`0` 误差)**：`2,865` 次 `FIQ`（`1,086` 次 `FIQ>IRQ`，`1,405` 次 `FIQ>SVC`）+ `1,164` 次 `IRQ` + `800` 次 `SVC`，零串扰 |
| **Gate 2：8 区 `PMSAv7` MPU 踩雷** | 8 区重叠优先级、USR `XN` 取指中止 (`A32`/`T32`)、`RO`/`SRD`/特权区/背景区数据中止与动态修复重执行 | **PASS (`9 / 9` 全过)**：`IFSR/IFAR` 与 `DFSR/DFAR` 精确匹配，违规写 100% 被硬件阻断并可原指令无损恢复 |
| **Gate 3A：官方 EEMBC CoreMark 1.0** | 上游官方 `coremark` 2K 参数分别以 `-marm -O3` 与 `-mthumb -O3` 编译实测 | **OFFICIAL CRC PASS (`0x72be`)**：**`A32` = `3.9183 CoreMark/MHz` (`1.111 IPC`)**；**`T32` = `3.7447 CoreMark/MHz` (`1.080 IPC`，代码体积省 `23.0%`)** |
| **Gate 3B：未修改 FreeRTOS `ARM_CRx`** | `-marm` 内核调度 3 个 `-mthumb` 任务 + 1 个 `-marm` 任务 + 跨 ISA 队列回调 + `FIQ` 异步打断 | **PASS (`failures = 0`)**：`128` 次跨 ISA Interworking 切换零 `CPSR.T` 错位，队列摘要 `0xa4c6c2e1` 100% 吻合 |
| **Gate 4：`10,511` 次 `FIQ` WCET/抖动** | 在 8 字 `LDM/STM` + `LDRD/STRD` + `UDIV` 高压混合负载下连续统计 `10,511` 次 `FIQ` 响应拍数 | **PASS**：`FIQ` 断言至 `0x1C` 首指令发射 **`Min = 1 拍`, `Max = 10 拍`, `Avg = 2.43 拍`, `Jitter = 9 拍`**（退休 `Max = 11 拍`，`>=12 拍` 样本为 `0`） |

---

*Copyright © 2026 Leg RISC Open Source Project Working Group. Licensed under Apache-2.0.*
