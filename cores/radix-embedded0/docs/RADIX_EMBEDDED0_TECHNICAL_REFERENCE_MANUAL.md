# Radix-Embedded0 (M0) 与 Radix-Embedded0Plus (M0+) 技术参考手册（TRM）

> **工作组**：`Leg RISC Open Source Project`  
> **架构代际**：`Leg v6` / `Legv6Embedded`（基于 `Leg v7` 向下兼容超集微架构设计）  
> **覆盖核心**：`Radix-Embedded0`（3 级流水线 M0 MCU） · `Radix-Embedded0Plus`（2 级零气泡流水线 M0+ 单/双核 MCU）  
> **版本标签**：`Leg2026-9`（`Apache-2.0`）

---

## 1. 为什么按 `Leg v7` 向下兼容体系设计 `Leg v6` M0 / M0+

由于 `Leg v7` 在编码与特权架构上天然向下兼容 `v6-M`，本家族直接复用经过实板千万拍验证的净室 `leg_uop_t` 微操作前端，并裁剪全组合除法器等重资源单元：

- **默认 `STRICT_V6M_ISA = 0`（v7 向下兼容超集模式）**：既能 100% 原生运行 `arm-none-eabi-gcc -mcpu=cortex-m0` / `-mcpu=cortex-m0plus` 编译的固件，也能无缝兼容 `Leg v7` Thumb-2 代码；
- **可选 `STRICT_V6M_ISA = 1`（严格 v6-M 门控模式）**：仅放行 `T16` 基础指令与 6 条架构级 32-bit 指令（`BL`、`MRS`、`MSR`、`DSB`、`DMB`、`ISB`），其余 32-bit 指令精确触发 `HardFault (#3)`。

---

## 2. `Radix-Embedded0` (M0) vs `Radix-Embedded0Plus` (M0+) 规格对比

| 架构指标 | `Radix-Embedded0` (`cores/radix-embedded0`) | `Radix-Embedded0Plus` (`cores/radix-embedded0plus`) |
| :--- | :--- | :--- |
| **`SCB->CPUID` (`0xE000_ED00`)** | `0x4C06_C200` | `0x4C06_C601` |
| **流水线级数** | **3 级顺序流水线**（`IF -> ID -> EX`） | **2 级零气泡流水线**（`IF -> ID/EX`，**跳转仅 1 周期、零冲刷气泡**） |
| **实测持续 IPC** | **`0.807 IPC`**（含 5 次嵌套异常与 CRC32） | **`0.977 IPC`（单核）** / **`1.906 IPC`（双核集群）** |
| **向量表重定位 (`SCB->VTOR`)** | 固定 `INIT_VTOR` (`0x0000_0000`) | **支持动态读写 `0xE000_ED08` 重定位至 ROM 或 SRAM (`0x2000_0100`)** |
| **单周期快速 I/O 总线 (`IOPORT`)** | 标准系统总线 GPIO (`0x4000_3000`) | **专用单周期 `IOPORT` (`0xD000_0000`)，支持 1 拍原子 `SET`/`CLR`/`XOR`** |
| **内存保护单元 (`MPU`)** | 平坦物理地址映射 | **8 区硬件 `PMSAv6` MPU (`0xE000_ED90..0xE000_EDA0`) + `CONTROL.nPRIV`** |
| **`LegVIC` 中断控制器** | 高 2 位优先级 (`0xC0`，4 级)，32 路外部 IRQ + `SVC`/`PendSV`/`SysTick` | 高 2 位优先级 (`0xC0`，4 级)，32 路外部 IRQ + `SVC`/`PendSV`/`SysTick` |
| **参考 SoC 形态** | `radix_embedded0_mcu_soc.sv`（单核含 UART/GPIO/双定时器） | **`radix_embedded0plus_dual_mcu_soc.sv`（RP2040 级双核 M0+ + `LegFabric-MC` 32 自旋锁 + IPI + 快口 SIO）** |

---

## 3. `Radix-Embedded0Plus` 单周期 `IOPORT` 与 `PMSAv6` MPU 寄存器映射

### 3.1 单周期 `IOPORT`（`0xD000_0000`，绕过系统总线仲裁）
- `0xD000_0000` `IOP_CORE_ID` (`RO`)：单周期返回当前核心编号（`0` 或 `1`）；
- `0xD000_0004` `IOP_GPIO_IN` (`RO`)：实时读取 32-bit 引脚电平；
- `0xD000_0010` `IOP_GPIO_OUT` (`R/W`)：32-bit 快速输出寄存器；
- `0xD000_0014 / 18 / 1C` `GPIO_SET` / `GPIO_CLR` / `GPIO_XOR` (`WO`)：**单周期硬件原子置位、清零、翻转**（支持双核同拍并发操作不同引脚零竞争！）；
- `0xD000_0020` `IOP_GPIO_OE` (`R/W`)：32-bit 输出使能。

### 3.2 8 区 `PMSAv6` MPU（`0xE000_ED90 .. 0xE000_EDA0`）
- `0xE000_ED90` `MPU_TYPE` = `0x0000_0800`（8 个统一保护区）；
- `0xE000_ED94` `MPU_CTRL`（`[2]=PRIVDEFENA`, `[1]=HFNMIENA`, `[0]=ENABLE`）；
- `0xE000_ED98` `MPU_RNR`（当前 Region `0..7`）；
- `0xE000_ED9C` `MPU_RBAR`（支持 `VALID` 位快速切换 Region）；
- `0xE000_EDA0` `MPU_RASR`（`XN` 不可执行、`AP[2:0]` 读写权限、`SRD[7:0]` 子区屏蔽、`SIZE[4:0]`）。高编号 Region 自动覆盖低编号重叠区，非特权越权访问精确陷入 `HardFault (#3)` 且零脏写。
