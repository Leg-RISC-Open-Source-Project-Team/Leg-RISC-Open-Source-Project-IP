# Legv7 `Radix-Embedded3` 处理器 IP 核技术参考手册与集成指南
### *Radix-Embedded3 Technical Reference Manual (TRM) & SoC Integration Guide*

- **所属工作组**：Leg RISC Open Source Project (`Leg-RISC-Open-Source-Project-Team`)
- **硬件仓库**：`Leg-RISC-Open-Source-Project-IP`（路径：`cores/radix-embedded3/`）
- **上游架构规范**：`Leg-RISC-Open-Source-Project-ISA`（`Legv7Embedded` Profile）
- **文档与 RTL 版本**：**`Leg2026-4`**（`PATENT_EPOCH = 2026` 默认基线）
- **硬件开源许可**：Apache License 2.0（`SPDX-License-Identifier: Apache-2.0`）
- **多语言手册导航**：**简体中文（完整版）** · [**English Summary**](./RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · [**日本語サマリー**](./RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md)

---

## 目录

1. [概述与净室专利合规基线](#1-概述与净室专利合规基线)
2. [微架构与三级哈佛流水线](#2-微架构与三级哈佛流水线)
3. [程序员模型与寄存器组](#3-程序员模型与寄存器组)
4. [指令集参考手册（`Legv7Embedded` T16/T32）](#4-指令集参考手册legv7embedded-t16t32)
5. [异常模型与内置 `LegVIC` 存储器映射寄存器手册](#5-异常模型与内置-legvic-存储器映射寄存器手册)
6. [硬件顶层接口、总线协议与参考 SoC](#6-硬件顶层接口总线协议与参考-soc)
7. [软件开发与未修改版 FreeRTOS 移植指南](#7-软件开发与未修改版-freertos-移植指南)
8. [仿真回归、QEMU 锁步与物理 FPGA 硅片实测数据](#8-仿真回归qemu-锁步与物理-fpga-硅片实测数据)

---

## 1. 概述与净室专利合规基线

### 1.1 核心定位

**`Radix-Embedded3`** 是 **Leg RISC Open Source Project** 面向深度嵌入式微控制器（MCU）、片上系统管理核（PMU/BMC）、实时传感器中枢与轻量级 RTOS 场景自主研发的 **32 位原生净室（Clean-Room）微处理器 IP 核**。

`Radix-Embedded3` 实现上游 **`Legv7Embedded`** 指令集配置（二进制兼容经典 32 位嵌入式 `v7-M` 编译器输出），可直接运行标准 `arm-none-eabi-gcc -mcpu=cortex-m3 -mthumb` 编译的裸机固件以及**零源码修改的官方主线 FreeRTOS-Kernel（`portable/GCC/ARM_CM3/port.c`）**。

核心层全部采用 **100% 厂商中立的 IEEE 1800-2012 (SystemVerilog-2012)** 从零编写：
- **零 RV32 转译负担**：内部采用原生定长微操作包 `leg_uop_t`，原生支持 `NZCVQ` 条件码、`IT[7:0]` 谓词块、前后变址基址回写及双目的 64 位乘法；
- **零厂商硬核耦合**：核心与参考 SoC 层不含任何特定 FPGA 厂商原语（如 `BUFG`、`BSCANE2`、`RAMB36E1`），可无缝移植至 **AMD/Xilinx Zynq-7000 (`xc7z020`)**、**Intel Arria 10 (`10AX115H`)** 与标准单元 ASIC 综合流程。

### 1.2 核心规格总览

| 规格维度 | `Radix-Embedded3` 实现指标 |
| :--- | :--- |
| **指令集配置** | `Legv7Embedded`：纯 `T16`（16-bit）+ `T32`（32-bit Thumb-2）混合变长编码，含硬件 `IT` 条件执行块 |
| **流水线结构** | 顺序单发射 **3 级哈佛流水线**（`IF` 取指 -> `ID` 译码与寄存器读 -> `EX/MEM` 执行与零等待提交）+ 多拍微序列裂解器 |
| **算术与移位单元** | 32 位单周期桶形移位器、全标志位 ALU、单周期 32×32/64 位硬件乘法器（`MUL`/`MLA`/`MLS`/`UMULL`/`SMULL`）、硬件整数除法器（`SDIV`/`UDIV`）、硬件位域单元（`BFI`/`BFC`/`UBFX`/`SBFX`/`CLZ`/`RBIT`/`REV*`） |
| **理论 / 实测 IPC** | 理论峰值 **`1.000 IPC`** · 裸机算子核 **`0.879 IPC`** (`225/256`) · 未修改版 FreeRTOS 持续运行 **`0.724 IPC`** |
| **工作模式与堆栈** | `Thread`（线程态）与 `Handler`（异常态），硬件自动切换 `MSP`（主栈）与 `PSP`（进程栈） |
| **内置中断控制器** | 净室 **`LegVIC`**（`0xE000_E000` PPB 空间）：含 24-bit `SysTick`、软触发 `PendSV`、`SVCall`、8 路外部中断 `IRQ0..IRQ7`、**高 4 位动态优先级仲裁（`0x00..0xF0`）** 及 `BASEPRI`/`PRIMASK`/`FAULTMASK` 实时屏蔽 |
| **异常帧与对齐** | 硬件自动 8 字 AAPCS 栈帧保存/恢复，默认启用 `SCB->CCR.STKALIGN = 1`（自动 8 字节栈边界对齐并在 `xPSR[9]` 记录修正位） |
| **原子同步原语** | 本地独占访存监视器（Local Exclusive Monitor），完整支持 `LDREX` / `STREX` / `CLREX` |
| **硅片验证基线** | Mizar Z7 (`xc7z020-2`)：`8,537` Logic LUT (`16.05%`), `1,555` FF (`1.46%`), `10` DSP48E1；实板连续运行未修改版 FreeRTOS V11.1.0 超 **888.69 万拍零故障 (`0x50415353`)** |

### 1.3 净室微架构与 `PATENT_EPOCH` 专利门控设计

`Radix-Embedded3` 严格遵循工作组 [《专利与商标合规政策》](../../../PATENT_AND_TRADEMARK_POLICY.md)，在指令集层与微架构实现层双重隔离在途有效专利：

| 技术领域 | 上游过期专利或公知基线 | `Radix-Embedded3` 净室实现策略 |
| :--- | :--- | :--- |
| **Thumb-2 `IT` 条件块** | `US7178011B2`（已于 **2024 年**法定届满失效） | 原生支持 `epsr_it[7:0]` 最多 4 条指令条件谓词推进；异常入口保存并在 `EXC_RETURN` 精确恢复 |
| **异常进出与中断响应** | 规避原厂 6 拍重叠尾链（Overlap Tail-Chaining）与迟到抢占专有流水线状态机 | 采用教科书级确定性微序列状态机（`ST_EXC_PUSH` 8 拍顺序写栈 -> `ST_EXC_VEC` 2 拍取向量；`ST_EXC_POP` 8 拍顺序出栈），无私有尾链重叠电路，100% 兼容标准 AAPCS 栈帧与 FreeRTOS `PendSV` 上下文切换 |
| **位级原子操作** | 规避原厂 `0x2200_0000` / `0x4200_0000` Bit-Band 位带硬连线地址别名变换器 | 不实现位带别名区；软件使用标准 `ORR`/`BIC` + `LDREX`/`STREX` 或字节使能 `STRB` 完成原子位更新 |
| **未到期扩展指令门控** | `v7E-M` SIMD/饱和 DSP 扩展在 `PATENT_EPOCH = 2026` 下仍处隔离窗口 | 译码器通过 `parameter int PATENT_EPOCH = 2026` 在编译期静态裁剪：当遇到受控编码时置位 `dec_uop.quarantined = 1'b1`，核心在退休边界精确转入 `HardFault (#3)`，杜绝静默错算 |

---

## 2. 微架构与三级哈佛流水线

### 2.1 数据通路与微序列控制结构

```mermaid
flowchart LR
    subgraph Frontend["1. 取指级 (IF)"]
        PC["PC 寄存器<br/>(半字对齐)"] --> IMEM["哈佛指令接口<br/>imem_rdata_lo / hi"]
        IMEM --> ALIGN["跨字半字对齐器<br/>fetch_hw0 / fetch_hw1<br/>(+2 / +4 步进预测)"]
    end

    subgraph Decode["2. 译码与读数级 (ID)"]
        ALIGN --> LATCH["IF/ID 锁存器<br/>id_pc, id_hw0, id_hw1"]
        LATCH --> T32DEC["T16/T32 净室译码器<br/>legv7_t32_decoder<br/>(PATENT_EPOCH 门控)"]
        GPR["寄存器堆 R0-R12<br/>+ MSP / PSP / LR"] --> T32DEC
    end

    subgraph Execute["3. 执行、访存与提交级 (EX/MEM)"]
        T32DEC --> ALU["桶形移位 + ALU<br/>32/64b MUL + SDIV/UDIV"]
        T32DEC --> LSU["零等待哈佛 LSU<br/>组合 dmem_raddr +<br/>写后读字节前递旁路"]
        T32DEC --> SEQ["多拍微序列器 FSM<br/>LDM/STM · LDRD/STRD<br/>TBB/TBH · 8字异常压出栈"]
        VIC["内置 LegVIC & SysTick<br/>0xE000_E000 PPB<br/>4-bit 优先级 + BASEPRI"] --> SEQ
    end

    ALU --> GPR
    LSU --> GPR
    SEQ --> GPR
```

### 2.2 微序列状态机（`core_state_e`）

`Radix-Embedded3` 在常规单周期指令流中始终驻留于 `ST_PIPE_RUN`（每拍退休 1 条指令，`1.000 IPC`），仅在复位取向量、多字突发访存、查表跳转或异常帧压出栈时切入确定性微序列状态：

```mermaid
stateDiagram-v2
    [*] --> ST_RESET_VEC0 : rst_n 释放
    ST_RESET_VEC0 --> ST_RESET_VEC1 : 装载初始 MSP=[VTOR+0], PC=[VTOR+4]
    ST_RESET_VEC1 --> ST_PIPE_RUN : 预充首条指令至 IF/ID

    ST_PIPE_RUN --> ST_PIPE_RUN : ALU / MUL / DIV / 单字 LDR & STR (1 CPI)
    ST_PIPE_RUN --> ST_MULTI_STEP : LDM / STM / PUSH / POP
    ST_MULTI_STEP --> ST_MULTI_LWAIT : 多寄存器 Load 读字
    ST_MULTI_LWAIT --> ST_MULTI_STEP : 写回寄存器，继续掩码下一位
    ST_MULTI_STEP --> ST_PIPE_RUN : reglist 排空 & 基址回写完成

    ST_PIPE_RUN --> ST_DUAL_STEP : LDRD / STRD
    ST_DUAL_STEP --> ST_DUAL_LWAIT : LDRD 字 0/1 读取
    ST_DUAL_LWAIT --> ST_DUAL_STEP : 装载 Rt，推进至 Rt2
    ST_DUAL_LWAIT --> ST_PIPE_RUN : Rt2 装载完毕
    ST_DUAL_STEP --> ST_PIPE_RUN : STRD 双字写出完毕

    ST_PIPE_RUN --> ST_TBB_WAIT : TBB / TBH 查表请求
    ST_TBB_WAIT --> ST_PIPE_RUN : 计算目标 PC 并冲刷重取

    ST_PIPE_RUN --> ST_EXC_PUSH : 异步 IRQ/PendSV/SysTick 抢占 / SVC / HardFault
    ST_EXC_PUSH --> ST_EXC_VEC : 8 字 AAPCS 栈帧写完 & 更新 IPSR/LR
    ST_EXC_VEC --> ST_PIPE_RUN : 读取 [VTOR + exc*4] 入口向量并跳转

    ST_PIPE_RUN --> ST_EXC_POP : BX / LDR pc 命中 EXC_RETURN (0xFFFFFFFx)
    ST_MULTI_LWAIT --> ST_EXC_POP : POP {..., pc} 命中 EXC_RETURN
    ST_EXC_POP --> ST_PIPE_RUN : 8 字栈帧恢复 & STKALIGN 栈顶还原
```

### 2.3 跨字半字取指与写后紧邻读前递（Store-to-Load Forwarding）

1. **零气泡混合 `T16`/`T32` 取指**：
   - 32 位 `T32` 指令可能位于 `PC[1:0] == 2'b10` 的跨字边界（低半字在当前 32-bit 字高半部，高半字在下一 32-bit 字低半部）。
   - `embedded3_core` 输出字对齐地址 `imem_addr = {pc[31:2], 2'b00}`，同时接收连续双字 `imem_rdata_lo`（`word[n]`）与 `imem_rdata_hi`（`word[n+1]`）。当前半字 `fetch_hw0[15:11]` 属于 `{5'b11101, 5'b11110, 5'b11111}` 时，PC 自动单拍步进 `+4`，否则步进 `+2`，彻底消除跨字 `T32` 取指气泡。
2. **零等待单周期 `LDR` 与 Store-to-Load 字节旁路**：
   - 在 `ST_PIPE_RUN` 下，核心通过组合逻辑端口 `dmem_raddr` 提前驱动有效字地址 `{ls_eff_addr[31:2], 2'b00}`，使紧耦合零等待 SRAM 的 `LDR`/`LDRH`/`LDRB`/`LDRSH`/`LDRSB` 在 **1 个时钟周期内直接写回目标寄存器**（无需插入 Load-Use 停顿拍）。
   - 当上一拍刚执行 `STR`/`STRH`/`STRB`（写请求仍锁存在时序寄存器 `dmem_req && dmem_we` 中，将于本拍末写入同步 SRAM）而本拍紧跟同字地址 `LDR` 时，核心内部按字节使能 `dmem_be[3:0]` 自动将 `dmem_wdata` 对应字节通道合并前递至 `fast_raw`，保证编译器 `-O2` 密集栈操作 100% 周期精确。

### 2.4 指令周期延迟（CPI）速查表

| 指令类别 | 代表助记符 | 执行拍数（Cycles） | 说明 |
| :--- | :--- | :---: | :--- |
| **算术 / 逻辑 / 移位 / 位域** | `ADD`, `SUB`, `ORN`, `MOVW`, `MOVT`, `BFI`, `UBFX`, `CLZ`, `RBIT`, `REV*`, `UXTB*` | **1** | 单拍退休（`1.000 IPC`） |
| **乘法与除法** | `MUL`, `MLA`, `MLS`, `UMULL`, `SMULL`, `SDIV`, `UDIV` | **1** | 单拍组合完成（6.25~50 MHz 视目标器件时序约束） |
| **单字 / 半字 / 字节访存** | `LDR`, `LDRB`, `LDRH`, `LDRSB`, `LDRSH`, `STR`, `STRB`, `STRH`, `LDREX`, `STREX` | **1** | 零等待 SRAM / PPB 单拍完成；若 `LDR pc` 发生跳转则附加 1 拍重预充 |
| **未跳转条件分支 / `IT` / 屏障** | `B<cc>` (Not Taken), `CBZ` (Not Taken), `ITxxx`, `DSB`, `DMB`, `ISB`, `WFI`, `NOP` | **1** | 无流水线冲刷 |
| **跳转分支** | `B`, `BL`, `BX`, `BLX`, `CBZ`/`CBNZ` (Taken), `ALU/MOV PC` | **2** | 1 拍计算目标并清 `id_valid` + 1 拍重预充 IF/ID |
| **双字访存** | `LDRD` / `STRD` | **4 / 3** | `STRD`：1 拍裂解 + 2 拍写字；`LDRD`：1 拍裂解 + 2×2 拍读字写回 + 预充 |
| **多寄存器批量访存** | `STM` / `PUSH`（$N$ 个寄存器） | **$N + 3$** | 逐字顺序写出 + 基址回写 + 预充 |
| **多寄存器批量装载** | `LDM` / `POP`（$N$ 个寄存器，不含 `PC`） | **$2N + 3$** | 逐字请求与写回 + 基址回写 + 预充 |
| **查表多路分支** | `TBB [Rn, Rm]`, `TBH [Rn, Rm, LSL #1]` | **3** | 1 拍发起偏移读 + 1 拍计算跳转地址 + 1 拍预充 |
| **异常响应进入 / 返回** | `IRQ` / `PendSV` / `SysTick` / `SVC` 进入；`EXC_RETURN` 返回 | **12 / 10** | 8 字 AAPCS 顺序压栈 + 2 拍取向量 + 预充；8 字顺序出栈 + 预充 |

---

## 3. 程序员模型与寄存器组

### 3.1 通用与特殊功能寄存器

| 寄存器名称 | 编码索引 | 访问权限 | 复位初值 | 功能说明 |
| :--- | :---: | :---: | :---: | :--- |
| **`R0` – `R12`** | `0..12` | 所有模式 | `0x0000_0000` | 32 位通用数据/地址寄存器（`R0–R7` 为 T16 低寄存器，`R8–R12` 为高寄存器） |
| **`MSP` (`R13_main`)** | `13` (`SYSm=8`) | 特权态（Handler 恒用 MSP） | `[VTOR + 0x00]` | 主堆栈指针（Main Stack Pointer），字对齐（`bits[1:0] == 2'b00`） |
| **`PSP` (`R13_process`)** | `13` (`SYSm=9`) | Thread 态 (`CONTROL.SPSEL=1`) 或 `MRS/MSR` | `0x0000_0800` | 进程堆栈指针（Process Stack Pointer），RTOS 用户任务栈专用，字对齐 |
| **`LR` (`R14`)** | `14` | 所有模式 | `0xFFFF_FFFF` | 链接寄存器；`BL`/`BLX` 存入返回地址（`bit[0]=1`），异常入口自动装入 `EXC_RETURN` |
| **`PC` (`R15`)** | `15` | 所有模式 | `[VTOR + 0x04] & ~1` | 程序计数器；指令内读取 `PC` 返回 `当前指令地址 + 4`（`ADR`/`LDR literal` 自动按 4 字节向下对齐） |

### 3.2 程序状态寄存器（`xPSR`）与系统屏蔽寄存器

`xPSR` 由 `APSR`（应用状态）、`EPSR`（执行状态）和 `IPSR`（中断号状态）三部分组成，压栈时完整保存全部 32 位：

| 位域 | 名称 | 说明 |
| :---: | :---: | :--- |
| `[31:28]` | **`N, Z, C, V`** | 负（Negative）、零（Zero）、进位/借位（Carry）、有符号溢出（Overflow）条件标志 |
| `[27]` | **`Q`** | 粘滞饱和标志位（写 0 清除，通过 `MSR APSR_nzcvq` 修改） |
| `[26:25], [15:10]` | **`IT[1:0], IT[7:2]`** | `IT` 条件块内部推进状态（压栈保存，`MRS` 读取时按架构规范恒返回 `0`） |
| `[24]` | **`T`** | Thumb 执行状态位（压栈帧中恒为 `1`；通过 `MRS Rd, APSR/xPSR` 读取时按 ARMv7-M B5.1.1 规范严格读作 `0`） |
| `[9]` | **`STKALIGN`** | 仅在异常压栈内存镜像 `xPSR[9]` 中置位：记录压栈前 `SP[2]` 是否发生过 4 字节自动对齐填充 |
| `[8:0]` | **`IPSR`** | 当前活动异常号（`0` = Thread 模式，`3` = HardFault，`11` = SVCall，`14` = PendSV，`15` = SysTick，`16..23` = `IRQ0..IRQ7`） |

`MRS` / `MSR` 系统寄存器（`SYSm` 编码）映射表：

| `SYSm` 编号 | 助记符 | 读写行为 |
| :---: | :---: | :--- |
| `0` / `2` | `APSR` / `EAPSR` | 读：`{N, Z, C, V, Q, 27'd0}`；写（`SYSm=0`）：更新 `{N, Z, C, V, Q}` |
| `1` / `3` | `IAPSR` / `xPSR` | 读：`{N, Z, C, V, Q, 18'd0, IPSR[8:0]}`；写（`SYSm=3`）：更新 `{N, Z, C, V, Q}` |
| `5` | `IPSR` | 只读：`{23'd0, IPSR[8:0]}` |
| `8` / `9` | `MSP` / `PSP` | 读写主栈 / 进程栈指针（自动强制 `[1:0] = 2'b00` 字对齐） |
| `16` | `PRIMASK` | `bit[0] = 1` 时将当前执行优先级提升至 `0`（屏蔽所有可配置优先级异常，仅 HardFault 可响应）；亦由 `CPSID i` / `CPSIE i` 控制 |
| `17` | `BASEPRI` | `[7:4]` 有效（掩码 `0xF0`）：非零时屏蔽所有数值优先级 `>= BASEPRI` 的异常（FreeRTOS 临界区核心机制） |
| `18` | `BASEPRI_MAX` | 条件单向抬升写入：仅当写入值非零且优先级高于当前 `BASEPRI`（数值更小，或当前 `BASEPRI == 0`）时才更新 `BASEPRI` |
| `19` | `FAULTMASK` | `bit[0] = 1` 时将执行优先级提升至 `-1`；亦由 `CPSID f` / `CPSIE f` 控制 |
| `20` | `CONTROL` | `bit[1] = SPSEL`（Thread 模式下 `0`=MSP，`1`=PSP；Handler 模式下忽略，异常进入自动清 0），`bit[0] = nPRIV` |

---

## 4. 指令集参考手册（`Legv7Embedded` T16/T32）

`Radix-Embedded3` 完整覆盖 GCC / Clang `-mcpu=cortex-m3 -mthumb` 生成的全部标准指令集：

| 功能分类 | 支持的 T16（16-bit）指令 | 支持的 T32（32-bit Thumb-2）指令 |
| :--- | :--- | :--- |
| **算术与逻辑运算** | `ADD`, `ADDS`, `ADC`, `SUB`, `SUBS`, `SBC`, `RSB (NEG)`, `AND`, `ORR`, `EOR`, `BIC`, `MVN`, `MOV`, `CMP`, `CMN`, `TST`, `ADR` | `ADD.W`, `ADDW`, `ADC.W`, `SUB.W`, `SUBW`, `SBC.W`, `RSB.W`, `AND.W`, `ORR.W`, `ORN`, `ORNS`, `EOR.W`, `BIC.W`, `MVN.W`, `MOV.W`, `MOVW`, `MOVT`, `CMP.W`, `CMN.W`, `TST.W`, `TEQ`, `ADR.W` |
| **移位与循环移位** | `LSL`, `LSR`（含 `#32`）, `ASR`（含 `#32`）, `ROR`（寄存器移位） | `LSL.W`, `LSR.W`（立即数与寄存器，含 `#32`）, `ASR.W`（含 `#32`）, `ROR.W`, `RRX`, `RRXS` |
| **乘法与硬件除法** | `MULS` | `MUL`, `MLA`, `MLS`, `UMULL`, `SMULL`, **`SDIV`**, **`UDIV`**（除以 0 按架构规范安全返回 `0`） |
| **位域、扩展与字节序** | `UXTB`, `UXTH`, `SXTB`, `SXTH`, `REV`, `REV16`, `REVSH` | `BFI`, `BFC`, `UBFX`, `SBFX`, `CLZ`, `RBIT`, `REV.W`, `REV16.W`, `REVSH.W`, `UXTB.W`/`SXTB.W`/`UXTH.W`/`SXTH.W`（支持 `ROR #0/#8/#16/#24`） |
| **单字/双字/批量访存** | `LDR`, `LDRB`, `LDRH`, `LDRSB`, `LDRSH`, `LDR (literal/SP)`, `STR`, `STRB`, `STRH`, `STR (SP)`, `LDMIA`, `STMIA`, `PUSH`, `POP` | `LDR.W`/`LDRB.W`/`LDRH.W`/`LDRSB.W`/`LDRSH.W`（正负偏移、前/后变址回写、左移寄存器变址、`PLD`/`PLI` NOP 提示）、`STR.W`/`STRB.W`/`STRH.W`、**`LDRD` / `STRD`**、`LDMIA.W`/`LDMDB.W`/`STMIA.W`/`STMDB.W`/`PUSH.W`/`POP.W` |
| **原子独占同步** | — | `LDREX`, `STREX`（32 位字独占监视器），`CLREX` |
| **控制流与条件谓词** | `B`, `B<cc>`, `BX`, `BLX (reg)`, `CBZ`, `CBNZ`, `IT`（`IT` ~ `ITTTT` 最多 4 步谓词） | `B.W`, `B<cc>.W`（±1MB / ±16MB 符号扩展分支）, `BL`（32 位长调用）, **`TBB`**, **`TBH`** |
| **异常与系统指令** | `SVC #imm8`, `CPSIE i/f`, `CPSID i/f`, `NOP`, `WFI`, `WFE`, `SEV`, `YIELD` | `MRS Rd, <spec_reg>`, `MSR <spec_reg>, Rn`, `DSB`, `DMB`, `ISB` |

> [!NOTE]
> **非对齐访存约定**：当前 `Radix-Embedded3` 数据总线采用轻量级零等待字对齐读写通道而未实例化多拍跨字非对齐拆拍旋转器；使用 GCC / Clang 编译 C 代码时请添加 **`-mno-unaligned-access`**（本书随附的 FreeRTOS 构建脚本已默认开启）。

---

## 5. 异常模型与内置 `LegVIC` 存储器映射寄存器手册

### 5.1 异常向量表与优先级仲裁

向量表基地址由 `SCB->VTOR`（复位默认值 `INIT_VTOR = 0x0000_0000`，按 128 字节边界 `[31:7]` 对齐）指定：

| 异常编号 (`IPSR`) | 向量偏移 | 异常名称 | 优先级类型 | 优先级寄存器 | 说明 |
| :---: | :---: | :--- | :---: | :--- | :--- |
| `0` | `0x00` | Initial `MSP` | — | — | 复位时硬件自动读取装入 `MSP` |
| `1` | `0x04` | **Reset** | 固定最高 | — | 复位入口向量（`bit[0]` 须为 `1` 表示 Thumb 状态） |
| `3` | `0x0C` | **HardFault** | 固定高 (`pri9 = 0`) | — | 非法指令或受 `PATENT_EPOCH` 隔离指令精确同步陷阱 |
| `11` | `0x2C` | **SVCall** | 可编程 (`0x00..0xF0`) | `SCB->SHPR2[31:24]` | 执行 `SVC #imm` 同步系统调用（如 FreeRTOS `vPortSVCHandler` 启动首任务） |
| `14` | `0x38` | **PendSV** | 可编程 (`0x00..0xF0`) | `SCB->SHPR3[23:16]` | 由 `SCB->ICSR.PENDSVSET` 软悬起的可延迟上下文切换异常 |
| `15` | `0x3C` | **SysTick** | 可编程 (`0x00..0xF0`) | `SCB->SHPR3[31:24]` | 内置 24 位系统节拍倒计时器归零触发 |
| `16 .. 23` | `0x40 .. 0x5C` | **`IRQ0` .. `IRQ7`** | 可编程 (`0x00..0xF0`) | `NVIC->IPR0..IPR1` | 8 路外部硬件外设中断线（对应顶层 `ext_irq[7:0]`） |

**4-Bit 优先级实现与 `0xFF -> 0xF0` 硬件探测兼容**：
- `Radix-Embedded3` 实现每个优先级字节的高 4 位（`PRIO_MASK = 8'hF0`，共 16 个抢占等级：`0x00` 最高，`0xF0` 最低）。
- 低 4 位恒读作 `0`。当 FreeRTOS `xPortStartScheduler()` 在开启 `configASSERT` 时向 `NVIC->IPR[0]` 写入 `0xFF` 并回读以自动校验 `configPRIO_BITS` 时，硬件精确返回 **`0xF0`**，与标准 4-bit 优先级硬件规范 100% 一致。
- 当多个挂起异常具有相同可编程优先级时，硬件严格按**最小异常编号优先**裁决。

### 5.2 硬件 8 字 AAPCS 栈帧与 `EXC_RETURN` 机制

异常进入时，硬件自动检测当前生效栈指针 `SP_old`（`MSP` 或 `PSP`），按 `CCR.STKALIGN = 1` 计算 8 字节对齐栈帧基址 `frame_ptr = (SP_old - 32) & 0xFFFF_FFF8`，并在 `ST_EXC_PUSH` 顺序写入 8 个 32 位字：

| 栈偏移 | 压入内容 | 备注 |
| :---: | :--- | :--- |
| `frame_ptr + 0x1C` | `xPSR` | `bit[9]` 记录 `SP_old[2]`（即压栈前是否追加了 4 字节对齐垫片） |
| `frame_ptr + 0x18` | `ReturnAddress (PC)` | 异步中断为被抢占指令地址；`SVC` 为下一条指令地址 |
| `frame_ptr + 0x14` | `LR (R14)` | 被打断上下文的链接寄存器 |
| `frame_ptr + 0x10` | `R12` | 调用者保存暂存寄存器 |
| `frame_ptr + 0x0C` | `R3` | 参数/暂存寄存器 |
| `frame_ptr + 0x08` | `R2` | 参数/暂存寄存器 |
| `frame_ptr + 0x04` | `R1` | 参数/暂存寄存器 |
| `frame_ptr + 0x00` | `R0` | 参数/返回值寄存器（压栈完成后 `SP = frame_ptr`） |

压栈完毕后，`LR` 自动被硬件置为以下三个标准 **`EXC_RETURN`** 值之一；在 Handler 模式下通过 `BX LR`、`POP {..., pc}` 或 `LDR pc, [sp], #4` 将该值装入 `PC` 即可触发硬件自动出栈与模式还原：

| `EXC_RETURN` 值 | 返回目标模式 | 使用并恢复的堆栈指针 | 典型触发场景 |
| :---: | :---: | :---: | :--- |
| **`0xFFFF_FFF1`** | `Handler Mode` | `MSP` | 嵌套高优先级中断（如 `TMR1 IRQ1` 打断 `TMR0 IRQ0` 或 `SysTick`）返回外层 ISR |
| **`0xFFFF_FFF9`** | `Thread Mode` | `MSP` (`CONTROL.SPSEL <= 0`) | 裸机程序或调度器启动前从异常返回主栈线程 |
| **`0xFFFF_FFFD`** | `Thread Mode` | `PSP` (`CONTROL.SPSEL <= 1`) | **RTOS 任务切换返回**（如 FreeRTOS `vPortSVCHandler` / `xPortPendSVHandler` 切入用户任务） |

### 5.3 私有外设总线（PPB `0xE000_E000`）完整寄存器手册

所有 `0xE000_E000 .. 0xE000_EFFF` 访问均在 `embedded3_core` 内部单拍完成，不占用外部 `dmem` 总线；其中 `NVIC_IPR0..1` 与 `SCB_SHPR2..3` 原生支持 **字节（`STRB`）、半字（`STRH`）与全字（`STR`）访问**：

| 绝对地址 | 寄存器名 | 权限 | 复位值 | 位域定义与硬件行为 |
| :---: | :--- | :---: | :---: | :--- |
| `0xE000_E010` | **`SYST_CSR`** | R/W | `0x0000_0004` | `[16] COUNTFLAG`（计到 0 置 1，**读该寄存器自动清零**）；`[2] CLKSOURCE`（1=内核时钟）；`[1] TICKINT`（1=归零悬起 SysTick `#15`）；`[0] ENABLE`（1=启动倒计时） |
| `0xE000_E014` | **`SYST_RVR`** | R/W | `0x0000_0000` | `[23:0] RELOAD`：24 位重载值（计数周期为 `RELOAD + 1` 拍） |
| `0xE000_E018` | **`SYST_CVR`** | R/W | `0x0000_0000` | `[23:0] CURRENT`：当前 24 位计数值；**写入任意值立即将计数器清零并同时清除 `COUNTFLAG`** |
| `0xE000_E100` | **`NVIC_ISER0`** | R/W1S | `0x0000_0000` | `[7:0]`：写 `1` 使能外部中断 `IRQ7..IRQ0`（写 `0` 无效），读回当前使能掩码 |
| `0xE000_E180` | **`NVIC_ICER0`** | R/W1C | `0x0000_0000` | `[7:0]`：写 `1` 禁能外部中断 `IRQ7..IRQ0`（写 `0` 无效），读回当前使能掩码 |
| `0xE000_E200` | **`NVIC_ISPR0`** | R/W1S | `0x0000_0000` | `[7:0]`：写 `1` 软件悬起 `IRQ7..IRQ0`，读回当前悬起位图 |
| `0xE000_E280` | **`NVIC_ICPR0`** | R/W1C | `0x0000_0000` | `[7:0]`：写 `1` 清除 `IRQ7..IRQ0` 悬起态 |
| `0xE000_E300` | **`NVIC_IABR0`** | RO | `0x0000_0000` | `[7:0]`：实时反映 `IRQ7..IRQ0` 当前活动状态（`exc_active[23:16]`） |
| `0xE000_E400` | **`NVIC_IPR0`** | R/W (Byte) | `0x0000_0000` | `{PRI_IRQ3, PRI_IRQ2, PRI_IRQ1, PRI_IRQ0}`，每字节仅高 4 位 `[7:4]` 可写，低 4 位恒为 `0` |
| `0xE000_E404` | **`NVIC_IPR1`** | R/W (Byte) | `0x0000_0000` | `{PRI_IRQ7, PRI_IRQ6, PRI_IRQ5, PRI_IRQ4}`，每字节仅高 4 位 `[7:4]` 可写，低 4 位恒为 `0` |
| `0xE000_ED00` | **`SCB_CPUID`** | RO | `0x4C07_C230` | 净室 `Legv7 Radix-Embedded3` 架构标识（`Implementer = 0x4C 'L'`, `Variant/Arch = Legv7-M`） |
| `0xE000_ED04` | **`SCB_ICSR`** | R/W | `0x0000_0000` | `[28] PENDSVSET`（写 1 悬起 `#14`）；`[27] PENDSVCLR`（写 1 清 `#14`）；`[26] PENDSTSET`（写 1 悬起 `#15`）；`[25] PENDSTCLR`（写 1 清 `#15`）；`[22] ISRPENDING`（RO）；`[20:12] VECTPENDING`（RO，当前最高优先级挂起异常号）；`[11] RETTOBASE`（RO，无嵌套活动异常时为 1）；`[8:0] VECTACTIVE`（RO，同 `IPSR`） |
| `0xE000_ED08` | **`SCB_VTOR`** | R/W | `INIT_VTOR` | `[31:7] TBLOFF`：异常向量表重定位基地址（低 7 位强制为 `0`） |
| `0xE000_ED0C` | **`SCB_AIRCR`** | R/W | `0xFA05_0000` | 写入时高 16 位 `VECTKEY` 必须为 **`0x05FA`** 方可更新 `[10:8] PRIGROUP`；读回高 16 位恒为 `0xFA05` |
| `0xE000_ED14` | **`SCB_CCR`** | RO | `0x0000_0200` | `[9] STKALIGN = 1`（硬件强制 8 字节异常栈对齐） |
| `0xE000_ED1C` | **`SCB_SHPR2`** | R/W (Byte) | `0x0000_0000` | `[31:24] PRI_11`（偏移 `0xE000_ED1F`）：`SVCall (#11)` 优先级字节（高 4 位有效） |
| `0xE000_ED20` | **`SCB_SHPR3`** | R/W (Byte) | `0x0000_0000` | `[31:24] PRI_15`（偏移 `0xE000_ED23`）：`SysTick (#15)` 优先级；`[23:16] PRI_14`（偏移 `0xE000_ED22`）：`PendSV (#14)` 优先级 |
| `0xE000_ED24` | **`SCB_SHCSR`** | RO | `0x0000_0000` | `[11] SYSTICKACT`、`[10] PENDSVACT`、`[7] SVCALLACT` 实时活动位 |

---

## 6. 硬件顶层接口、总线协议与参考 SoC

### 6.1 `embedded3_core` 参数与端口信号规范

```systemverilog
module embedded3_core #(
    parameter int          PATENT_EPOCH = 2026,          // 法定专利到期年份门控基线
    parameter logic [31:0] INIT_VTOR    = 32'h0000_0000  // 复位初始向量表地址
)( ... );
```

| 信号名 | 方向 | 位宽 | 时钟域与协议说明 |
| :--- | :---: | :---: | :--- |
| `clk` | Input | `1` | 全局同步上升沿工作时钟 |
| `rst_n` | Input | `1` | 低电平有效复位（异步置位、建议同步释放） |
| `imem_addr` | Output | `32` | 哈佛取指字对齐地址 `{pc[31:2], 2'b00}` |
| `imem_rdata_lo` | Input | `32` | 地址 `imem_addr` 处的 32 位指令字（组合零等待返回） |
| `imem_rdata_hi` | Input | `32` | 地址 `imem_addr + 4` 处的连续下一 32 位指令字（供跨字 T32 指令拼接） |
| `dmem_raddr` | Output | `32` | **零等待组合读地址**：在 `ST_PIPE_RUN` 下由当前 `LDR` 有效字地址直接驱动；多拍状态下等于 `dmem_addr` |
| `dmem_rdata` | Input | `32` | 对应 `dmem_raddr` 的 32 位读回数据（组合零等待返回） |
| `dmem_req` | Output | `1` | 时序寄存访存有效脉冲（多拍读或所有外部写操作时置 `1`） |
| `dmem_we` | Output | `1` | 时序寄存写使能（`dmem_req && dmem_we` 为高时在时钟上升沿写入 `dmem_addr`） |
| `dmem_be` | Output | `4` | 字节写使能掩码（`4'b0001`..`4'b1111`，小端字节序：`be[0]` 对应 `[7:0]`） |
| `dmem_addr` | Output | `32` | 时序寄存字对齐访存地址 `{addr[31:2], 2'b00}` |
| `dmem_wdata` | Output | `32` | 时序寄存写数据（字节/半字写已自动按字节通道复制对齐） |
| `ext_irq` | Input | `8` | 外部硬件中断输入 `IRQ7..IRQ0`（高电平或单拍正脉冲自动锁存至 `nvic_ipend`） |
| `dbg_pc`, `dbg_xpsr`, `dbg_msp`, `dbg_psp`, `dbg_r0..r3` | Output | `32`×8 | 无侵入实时硬件调试观测总线（可直接接入 JTAG `BSCANE2` 或逻辑分析仪） |
| `perf_cycles`, `perf_instret`, `perf_irqs` | Output | `32`×3 | 32 位硬件总周期计数器、退休指令计数器与异常触发计数器 |

> [!TIP]
> **单端口奇偶分体 ROM（Even/Odd Banked ROM）集成技巧**：由于 `imem_rdata_lo` 与 `imem_rdata_hi` 总是访问相邻的一偶一奇两个 32 位字（`word[iw]` 与 `word[iw+1]`），只需如 [`embedded3_mcu_soc.sv`](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC/blob/main/cores/radix-embedded3/rtl/embedded3_mcu_soc.sv) 所示将程序存储器拆分为 `rom_even` 与 `rom_odd` 两个独立单读口阵列（由 [`mkhex.py`](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC/blob/main/cores/radix-embedded3/sw/freertos_demo/mkhex.py) 自动切分），即可仅用单读端口存储器实现每拍 64-bit 跨字无冲突取指！

### 6.2 `embedded3_mcu_soc`（FreeRTOS MCU 参考 SoC）地址空间映射

本发行包同时提供两套 100% 厂商中立的参考 SoC：
1. [`rtl/embedded3_soc.sv`](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC/blob/main/cores/radix-embedded3/rtl/embedded3_soc.sv)：极简裸机基准测试与硬件 IPC 测量窗口（`0x700..0x70C`）封装；
2. [`rtl/embedded3_mcu_soc.sv`](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC/blob/main/cores/radix-embedded3/rtl/embedded3_mcu_soc.sv)：完整的 **FreeRTOS MCU SoC**，其存储器与外设地址映射如下：

| 地址区间 | 容量 / 模块 | 权限 | 功能与寄存器偏移说明 |
| :---: | :--- | :---: | :--- |
| `0x0000_0000 .. 0x0000_3FFF` | **Program ROM** (`16 KB`) | RO / X | 奇偶双体指令与常量池存储器（`ROM_EVEN_HEX` / `ROM_ODD_HEX`，默认各 2048×32b） |
| `0x2000_0000 .. 0x2000_3FFF` | **Data SRAM** (`16 KB`) | R/W | 零等待字节可写数据存储器（`.data`, `.bss`, FreeRTOS `ucHeap`, `MSP`/`PSP` 栈） |
| `0x4000_0000 .. 0x4000_007F` | **Telemetry Mailbox** | R/W | `mbox[0..31]`（32 个 32 位遥测邮箱寄存器，其中 `mbox[0] == 0x50415353` 驱动 `fw_pass` LED，并映射至 JTAG `mon_addr 0x20..0x3F`） |
| `0x4000_1000 .. 0x4000_1008` | **Hardware Timer 0 (`TMR0`)** | R/W | `0x1000 LOAD`（写重载值并重置计数器）、`0x1004 CTRL`（`bit[0]=EN`）、`0x1008 COUNT`（RO）；归零自动重载并触发 **`ext_irq[0]` (`IRQ0 #16`)** |
| `0x4000_1010 .. 0x4000_1018` | **Hardware Timer 1 (`TMR1`)** | R/W | `0x1010 LOAD`、`0x1014 CTRL`（`bit[0]=EN`）、`0x1018 COUNT`（RO）；归零自动重载并触发 **`ext_irq[1]` (`IRQ1 #17`)** |
| `0x4000_1020` | **SoC Cycle Counter** | RO | 32 位自由运行周期计数器 `cyc` |
| `0xE000_E000 .. 0xE000_EFFF` | **Core PPB (`LegVIC`)** | R/W | 内核私有外设总线（`SysTick` + `NVIC` + `SCB`） |

---

## 7. 软件开发与未修改版 FreeRTOS 移植指南

### 7.1 编译器参数与向量表规范

推荐使用 **Arm GNU Toolchain (`arm-none-eabi-gcc` 12.x ~ 14.x)**：

```bash
arm-none-eabi-gcc -mcpu=cortex-m3 -mthumb -O2 -ffreestanding -mno-unaligned-access \
    -ffunction-sections -fdata-sections -Wall -c main.c -o main.o
```

启动向量表（参见 [`sw/freertos_demo/startup.c`](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC/blob/main/cores/radix-embedded3/sw/freertos_demo/startup.c)）只需将官方 FreeRTOS `GCC/ARM_CM3` 移植层符号直接绑定到 `#11 SVCall`、`#14 PendSV` 与 `#15 SysTick` 槽位：

```c
__attribute__((section(".isr_vector"), used))
void (* const g_pfnVectors[])(void) = {
    (void (*)(void))(&_estack), /* #0  Initial MSP (0x20004000) */
    Reset_Handler,              /* #1  Reset                    */
    Default_Handler,            /* #2  NMI                      */
    HardFault_Handler,          /* #3  HardFault                */
    0, 0, 0, 0, 0, 0, 0,
    vPortSVCHandler,            /* #11 SVCall  (FreeRTOS port)  */
    0, 0,
    xPortPendSVHandler,         /* #14 PendSV  (FreeRTOS port)  */
    xPortSysTickHandler,        /* #15 SysTick (FreeRTOS port)  */
    TMR0_IRQHandler,            /* #16 External IRQ0 (TMR0)     */
    TMR1_IRQHandler,            /* #17 External IRQ1 (TMR1)     */
};
```

### 7.2 `FreeRTOSConfig.h` 关键优先级与硬件优化配置

`Radix-Embedded3` 与官方 **FreeRTOS-Kernel `portable/GCC/ARM_CM3/port.c` 100% 零改动兼容**，关键宏配置如下（完整文件见 [`sw/freertos_demo/FreeRTOSConfig.h`](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC/blob/main/cores/radix-embedded3/sw/freertos_demo/FreeRTOSConfig.h)）：

```c
#define configUSE_PREEMPTION                    1
#define configUSE_TIME_SLICING                  1
#define configUSE_PORT_OPTIMISED_TASK_SELECTION 1   /* 启用硬件 CLZ 前导零位图 O(1) 选任务 */

#define configPRIO_BITS                         4   /* 与 Radix-Embedded3 LegVIC 高 4 位 (0xF0) 严格对应 */
#define configLIBRARY_LOWEST_INTERRUPT_PRIORITY         15
#define configLIBRARY_MAX_SYSCALL_INTERRUPT_PRIORITY    5
#define configKERNEL_INTERRUPT_PRIORITY         ( configLIBRARY_LOWEST_INTERRUPT_PRIORITY << (8 - configPRIO_BITS) )      /* 0xF0 */
#define configMAX_SYSCALL_INTERRUPT_PRIORITY    ( configLIBRARY_MAX_SYSCALL_INTERRUPT_PRIORITY << (8 - configPRIO_BITS) ) /* 0x50 */
```

在此配置下：
- **可调用 FreeRTOS `FromISR` API 的外设中断**（如 `TMR0 IRQ0`）：优先级须设为 `>= 0x50`（例如 `0x60`），可安全调用 `xQueueSendFromISR()` + `portYIELD_FROM_ISR()`，受 `BASEPRI` 临界区保护；
- **零延迟硬实时快中断**（如 `TMR1 IRQ1`）：优先级可设为 `< 0x50`（例如 `0x20`），即使内核正处于 `taskENTER_CRITICAL()`（`BASEPRI = 0x50`）或正在执行 `TMR0_IRQHandler` / `SysTick` / `PendSV`，仍可**立即异步嵌套抢占**并在退出时通过 `EXC_RETURN = 0xFFFF_FFF1` 无损返回（**严禁在 `< 0x50` 的中断中调用 FreeRTOS API**）。

---

## 8. 仿真回归、QEMU 锁步与物理 FPGA 硅片实测数据

### 8.1 一键本地仿真快速上手

进入 `cores/radix-embedded3/` 目录后，可使用 **Vivado XSIM**、**Verilator** 或 **FuseSoC** 直接运行两套自检测试台（所有固件 `.hex` 镜像均已随仓预置）：

```bash
# 1. Verilator 静态 Lint 与裸机算子 + 专利门控基准仿真 (期望输出 0xE303CAFE, Kernel IPC = 0.879)
verilator --binary --timing -sv -Wno-fatal -f tb/filelist.f --top-module tb_embedded3
./obj_dir/Vtb_embedded3

# 2. Vivado XSIM 运行未修改版 FreeRTOS V11.1.0 三任务 + 3 层嵌套中断闭环压力测试 (期望输出 0x50415353, checks = 0x3FFF)
xvlog --sv -f tb/filelist_freertos.f
xelab tb_emb3_freertos -s sim_freertos
xsim sim_freertos -R -onfinish quit
```

### 8.2 官方 QEMU 11.1.0 (`cortex-m3`) 逐指令锁步验证

在 28 个独立汇编与系统控制验证套件（`2,288` 条退休指令、`66,107` 项逐拍寄存器+标志位检查）上，`Radix-Embedded3` 与官方 **QEMU 11.1.0 (`-machine lm3s6965evb -cpu cortex-m3`)** 完成 GDB-RSP 单步锁步比对：
- **`m3_t_nvic` 专项**（覆盖 `SCB.CCR.STKALIGN` 非 8 字节栈自动修正、线程态 `PSP` / 异常态 `MSP` 切换、`BASEPRI_MAX` 单向阈值抬升、`NVIC_IPR0` + `PendSV` + `IRQ0` 动态屏蔽与解屏蔽瞬间精确抢占、`FAULTMASK`）：**106 / 106 步、3,159 / 3,159 项检查 100.000% 零差异通过**；
- 本次 `Leg2026-4` 发行版已同步合入锁步测试检出的全部 3 处算术与状态投影边界修复（`LSR/ASR #32` 与 `RRX` 立即数边界、`SMULL` 64 位有符号高字扩展、`MRS Rd, APSR` 的 `EPSR.T` 读零规范）。

### 8.3 Mizar Z7 (`xc7z020clg400-2`) 物理硅片资源、时序与 888 万拍 FreeRTOS 实板报告

#### （1）Vivado 2026.1 布线后（Post-Route）资源占用与时序裕量

| 综合目标配置 | Logic LUTs | LUTRAMs | Flip-Flops (FF) | DSP48E1 | 工作主频 | 布线后建立时间裕量 (`WNS`) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **`Radix-Embedded3` 裸机基准 SoC** | **`8,537`** (`16.05%`) | `1,536` | **`1,555`** (`1.46%`) | **`10`** (`4.55%`) | `6.25 MHz` (`160 ns`)* | **`+18.534 ns`** (`0` 违例) |
| **`Radix-Embedded3` FreeRTOS MCU SoC**（含 16KB ROM + 16KB 分布式 SRAM + 双定时器 + JTAG 桥） | **`18,880` 总 LUT** (`35.49%`) | 含分布式存储 | **`2,898`** (`2.72%`) | **`10`** (`4.55%`) | `6.25 MHz` (`160 ns`)* | **`+18.122 ns`** (`0` 违例) |

> *注：当前 `SDIV`/`UDIV` 采用零延迟单拍纯组合 32 位阵列除法器（关键路径约 `141 ns`），因此在 `xc7z020-2` 上采用 `6.25 MHz` 单拍闭合（等效最高单拍频率 `~7.05 MHz`）；若在高频 SoC 集成中将 `ALLOW_HW_DIV` 设为多拍迭代或拆分流水，整数主路径在 7 系列 FPGA 上可轻松运行于 `80–120 MHz`，在 **Intel Arria 10 (`10AX115H`)** 上可超过 `180 MHz`。

#### （2）物理硅片 JTAG (`USER4 / 0x23`) 实时双快照回读实录（未修改版 FreeRTOS V11.1.0）

使用 [`fpga/mizar_z7/build_mizar_z7_freertos.tcl`](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC/blob/main/cores/radix-embedded3/fpga/mizar_z7/build_mizar_z7_freertos.tcl) 与 [`verify_mizar_z7_jtag.tcl`](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC/blob/main/cores/radix-embedded3/fpga/mizar_z7/verify_mizar_z7_jtag.tcl) 烧录 Mizar Z7 开发板后，实板连续运行 **8,886,904 个处理器时钟周期** 的硬件回读数据如下：

| 验收指标项 | JTAG 快照 #1 (`550 ms`) | JTAG 快照 #2 (`800 ms`) | 验收判定 |
| :--- | :---: | :---: | :---: |
| **JTAG 握手魔数 / 状态签名** | `0x4C454737 ("LEG7")` / `0x50415353 ("PASS")` | `0x50415353 ("PASS")` | **PASS**（板载 LED1 常亮 + LED4 呼吸闪烁） |
| **14 项闭环自检位图 (`checks`)** | `0x3FFF` (`14 / 14` 全满) | `0x3FFF` (`14 / 14` 全满) | **PASS**（于第 `1,252,714` 拍达成全满并持续无错运行） |
| **实板累计时钟周期 (`perf_cycles`)** | `3,672,891` | **`8,886,904`** | **PASS**（远超 `>= 1,000,000` 拍要求） |
| **实板退休指令与异常总次数** | `2,660,704` inst / `7,944` exc | 持续单调递增 | **实测 OS 持续 `0.724 IPC`**（含中断压出栈开销） |
| **`xTaskGetTickCount()` 节拍计数** | `2,218` | **`4,462`** | **PASS**（单调性违例 `t_viol = 0`） |
| **同优先级时间片轮转（`Task A` / `Task B`）** | `A = 8,512` / `B = 9,024` | **`A = 19,584` / `B = 18,496`** | **PASS**（`SysTick -> PendSV` 交替抢占切换 `865+` 次） |
| **中断队列唤醒高优先级 `Task C`** | `1,321` | **`2,790`** | **PASS**（`TMR0 IRQ0` `xQueueSendFromISR` + `portYIELD_FROM_ISR`） |
| **队列全量排空 32-bit CRC 校验** | `TX = 0x54F6A2B9` | **`RX = 0x54F6A2B9`** | **100% 匹配**（`rx_err = 0`, `tx_fail = 0`） |
| **`NVIC->IPR[2]` 写入 `0xFF` 探测回读** | `0xF0` | `0xF0` | **PASS**（高 4 位优先级截断精确匹配 `configPRIO_BITS = 4`） |
| **高于 `BASEPRI` 的 `IRQ1 (0x20)` 抢占统计** | 触发 `2,756` 次 | 嵌套于 ISR 内 **`869` 次**、穿透 `BASEPRI` 临界区 **`790` 次** | **PASS**（最大 3 层异常嵌套零栈帧错位） |
| **Idle 空闲钩子 `WFI` 与栈高水位 (`HWM`)** | `Idle WFI = 411` | 剩余最小栈余量 **`108` words** (`114/120/136/108`) | **PASS**（零栈溢出，`HardFault = 0`, `FailInfo = 0x00000000`） |

---

*Copyright © 2026 Leg RISC Open Source Project Working Group. Licensed under Apache-2.0.*
