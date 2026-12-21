# Changelog — Leg-RISC-Open-Source-Project-IP

本仓库遵循工作组统一版本规范：**`Leg<YYYY>-<N>`**。

---

## [`Leg2026-27`] — 2026-12-21

- **Max9 全系双精度浮点（FP64）全乱序流水线、旁路 Radix-16 除/开方与 8 字节内存地址消歧**：
  - [`common/legv7/leg_vfp_fpu.sv`](./common/legv7/leg_vfp_fpu.sv)：`VDIV`/`VSQRT` 迭代核心升级为 **Radix-16 恢复余数（4 bits/cycle）**，FP64 迭代周期 `28 → 14` 拍、FP32 `28 → 7` 拍，独立 `vfp.py` **25,624/25,624** 0-ULP 与 5 位粘滞标志全过；
  - [`cores/radix-max9/rtl/max9_core.sv`](./cores/radix-max9/rtl/max9_core.sv)：新增 `vrat_hi[0:31]` 64 位寄存器别名重命名、FP32/FP64 统一 3 拍全流水线加/乘/乘加通道（`CDB2`）、独立旁路 `VDIV`/`VSQRT` 通道（`CDB4`）、无条件 `VLDR.64`/`VSTR.64` 投机 2 拍读取与双槽 Store Buffer 入队、Ultra 4 宽浮点派发/退休，以及 `select_mem` 8 项 Store 地址消歧（严格按完整 8 字节 `[addr, addr+7]` 判冲突，且任意地址未就绪的更老 Store 严格 `stop=1` 阻塞）；
  - **实测双精度 `nbody` 全面提速且 0-ULP 逐位一致**：`Max9 (16 ROB)` `1,883,095 → 909,410`（**2.07×**，0.284 IPC）、`Max9Performance (32 ROB)` `1,872,626 → 312,336`（**6.00×**，0.827 IPC）、`Max9Ultra (64 ROB)` `1,872,624 → 252,086`（**7.43×**，**1.024 IPC**）；
  - **CoreMark 同步进一步提速**：零等待 `Max9Performance` `207,697 → 206,467`（**4.843 CM/MHz**）、`Max9Ultra` `190,093 → 186,669`（**5.357 CM/MHz**）；1 拍同步 SRAM（`LEG_SYNC=1`）`229,769 → 226,990`（**4.405 CM/MHz**）、`226,762 → 220,212`（**4.541 CM/MHz**）；`LEG_OOO=1` `402,465` / `397,577` 零回退；
  - **严格正确性回归**：新增定向跨宽度/未就绪基址锁步用例 `fp64_alias`（`VSTR.64`/`VLDR.64`/`STRB`/`STRH`/`LDR`/`LDRB`/`LDRH` + 延迟基址 `MUL -> STR`），全系 QEMU 锁步升至 **54,287/54,287**（Perf/Ultra）与 **50,202/50,202**（Max9 16-ROB），`LEG_SYNC=1` 与 9/9 `ultra.NANO` SMP 全部通过；
- **同口径开源 RISC-V（OpenHW CVA6）CoreMark 实测对照**：
  - 在 [`verification/legv7max/benchmark/rv_ref/`](./verification/legv7max/benchmark/rv_ref/) 补齐 OBI 1.6 1 拍同步 SRAM 测试台 `tb_cva6_obi.sv` 与自动化脚本 `sim_cva6.py`（支持 Verilator / XSIM）；
  - 同一份 CoreMark `96a71e47`（GCC 14.2 `-O2`，1 拍同步 SRAM，5/5 CRC）下，实测 `OpenHW CVA6@bc70d82d`：`cv32a60x` 1 宽 `403,903`（`rv32im`）/ `395,539`（`rv32im_zba_zbb`）/ `367,395`（`rv32imc_zba_zbb`）；`profile_perf32_obi` 2 宽 `271,513`（`3.683 CM/MHz`）/ `267,293`（`3.741 CM/MHz`）/ `250,169`（`3.997 CM/MHz`）；附诚实 Fmax/面积口径说明。

## [`Leg2026-26`] — 2026-12-21

- **完整 IEEE-754 `VFPv3-D16` 共享浮点单元（[`common/legv7/leg_vfp_fpu.sv`](./common/legv7/leg_vfp_fpu.sv)）正式接入 Max9 全系（`Max9` / `Max9Performance` / `Max9Ultra`）**：
  - 统一 `16×64-bit` 寄存器堆（`D0..D15` 与 `S0..S31` 物理别名对齐），全面替换旧版 `legv7_vfp_unit.sv`；
  - 完整支持 FP32 / FP64 算术（`VADD`/`VSUB`/`VMUL`/`VNMUL`、非融合两步舍入 `VMLA`/`VMLS`/`VNMLA`/`VNMLS`、可冲刷迭代 `VDIV`/`VSQRT`、`VCMP`/`VCMPE`/`VABS`/`VNEG`/`VMOV`（含 `#imm8` 与 `GPR ↔ D`）、`VCVT`/`VCVTR`）、4 种 IEEE-754 舍入模式、`FPSCR.DN`/`FZ` 与 5 位粘滞异常标志（`IOC`/`DZC`/`OFC`/`UFC`/`IXC`），同时隔离 2036 融合 `VFMA.F32/F64`；
  - 补齐 CP11 双精度访存（`VLDR.64`/`VSTR.64`/`VLDM.64`/`VSTM.64`/`VPUSH.64`/`VPOP.64`）及 Thumb `VLDR` 的 `Align(PC, 4)`；
  - 新增标准硬浮点双精度 5 天体基准 [`nbody.py`](./verification/legv7max/benchmark/nbody.py)（`-mfpu=vfpv3-d16 -mfloat-abi=hard`，0 处软浮点调用，258,263 条指令），三核初/末能量均 **0-ULP 逐位一致**（`base` 1,883,095 / `performance` 1,872,626 / `ultra` 1,872,624 拍）；
- **Max9 首发版 16 项 ROB、Ultra 8 笔在途读、停顿遥测与 5 万+ 步随机锁步封板**：
  - 首发 `Max9` 扩至 16 项 ROB；`Max9Ultra` 扩至 3-bit `rd_id` / 8 项 MSHR（定向压力实测满 8 笔在途读）；新增 `rob_full`/`mshr_full`/`sb_full`/`iq_bank_full`/`lsu_stop_cycles` 计数；
  - 完整 `FPSCR` 采样 + `fp64`/`fp64_flags`/`fp64_mem` + 16 组 A32/Thumb-2 随机流锁步全部通过（`Max9Performance`/`Max9Ultra` **54,247/54,247**、`Max0Plus` **54,156/54,156**、`Max9` **50,162/50,162**）；
  - 补齐 `Dhrystone 2.1`（100 轮：`58,104` / `46,857` / `43,717` 拍）与 `rv_ref/` RISC-V 对照脚本；`LEG_STRICT=1` CoreMark 零等待（`207,697` / `190,093` 拍）与 `LEG_OOO=1`（`402,465` / `397,577` 拍）零回退通过。

## [`Leg2026-25`] — 2026-12-20

- **Max9Performance / Max9Ultra 乱序核心三阶段 IPC 大幅提升（`cores/radix-max9/rtl/max9_core.sv`）**：
  - **Phase 1（前端 / 发射队列 / 重命名）**：BTB 扩至 256 项并支持无条件 A32 `B`/`BL` 零缺失直算目标；`IQ_SIZE` 扩至 12（Perf）/ 16（Ultra）并引入双整数口负载动态分配；解除无条件 `BL` 重命名阻塞并拆离 `UOP_MULTI_MEM`/`UOP_DUAL_MEM`/`UOP_DIV` 预排空约束；数据 Store 不再误清 DSB μop 缓存与预取缓冲；
  - **Phase 2（统一乱序 LSU + `mem_wb` 基址解耦）**：新增 `rat_hi[0:14]` 与 `cdb3_hi` 副写口，彻底消除无条件前/后变址回写访存的 `base_conflict`（CoreMark 中 `50,118 → 0`）；将投机非队首 Load + Store Buffer 前递扩展至零等待 RAM 与 `LEG_SYNC=1`（1 拍同步 SRAM），并向 `LEG_OOO=1` 同样放开 `mem_wb` 访存；
  - **Phase 3（Max9Ultra 通用 3–4 宽派发与退休）**：为 `ULTRA=1` 开放通用算术/乘/加载/存储 3–4 宽重命名与退休通道（CoreMark 中 4 宽派发包占比达 31.2%，实测甩开 Performance）；
  - **实测结果与全量零回退校验**：CoreMark 零等待周期 `Max9Performance` **`331,663 → 207,697`**（**4.82 CM/MHz**，+59.7%，`armv7ve` `207,419`）、`Max9Ultra` **`331,368 → 190,509`**（**5.25 CM/MHz**，+73.9%，`armv7ve` `191,728`）；`LEG_SYNC=1` 同步 SRAM 同步跃升至 **4.35 / 4.41 CM/MHz**（+70.3% / +72.5%）；`LEG_OOO=1` 将 1.86 万条 `mem_wb` Load 纳入真实 3–6 拍乱序读口压测（总读 `41,753 → 60,395`），周期持平（`455,525` / `453,360`）；4 核 QEMU 逐指令锁步（4,272/4,272）、11/11 异常回滚、`lsu.py`/`divide.py`/`tage.py`/14 组 CoreMark 5/5 CRC 全部通过。

## [`Leg2026-24`] — 2026-12-20

- **正式独立发布可配置多主共享系统级缓存互联 IP `LegSLC`（[`cores/leg-slc/`](./cores/leg-slc/)）**：
  - 提供参数化 1–8 主轮转仲裁、`SLC_KB`/`WAYS`/`LINE_BYTES`/`CACHEABLE_HI4` 全配置、写回写分配、非缓存旁路、1 周期对端侦听失效广播与 MMIO 控制/遥测窗（`+0x00..+0x1C`）；
  - 随包发布 FuseSoC 清单 [`leg_slc.core`](./cores/leg-slc/leg_slc.core)（`leg:interconnect:leg_slc:1.0.0`）、[`RELEASE_MANIFEST.json`](./cores/leg-slc/RELEASE_MANIFEST.json)、中/英/日三语技术参考手册与严格模式自检测试台 `tb_leg_slc.sv`（XSIM 与 Verilator `-Werror-WIDTH -Werror-LATCH` 通过：`hits=106, misses=103, evictions=79, snoops=117`）。
- **Max9 模块化微架构增强与全系硬件除法放开**：
  - 独立拆出 `leg_bp_tagescl`（192 位 5 表 TAGE + Loop + GEHL SC + RAS）、`leg_dsb_cache`（2 路 μop 缓存）、`leg_mmu_tlb`（两级 ITLB/DTLB/L2 STLB + ASID）、`leg_cache_hier`（可配 L1/L2/L3，设 `L3_KB=0` 可直连外部 `LegSLC`）与 RISC-V 风格 Radix-4 + CLZ 硬件除法器 `leg_fast_div`（1 拍快速路径，均值 6.62 拍、最差 17 拍）；
  - 默认 `PATENT_EPOCH=2026` 放开 Max 系列 A32/Thumb-2 `SDIV`/`UDIV`，并补齐 14 组零等待/`LEG_SYNC=1`/`LEG_OOO=1` CoreMark 实测及 Cortex-A5/A7/A9/A17 脏环境对比（见 [benchmark/README.md](verification/legv7max/benchmark/README.md)）。

## Leg2026-23 · 2026-12-18

Max9Performance 和 Max9Ultra 的 ROB 分别扩至 32 和 64 项。补充 [19 组锁步、异常回滚、分支与访存实测、Max0Plus 综合](verification/legv7max/)。同步 Max0Performance Cortex-A7 锁步数据，26 套全部通过。

## Leg2026-20 · 2026-12-18

新增 Max0Plus、Max9Performance 和 Max9Ultra，提供逐指令锁步和 IPC 测试。LegSCU 增加待写冲突检测。系统平台、固件与板级工程迁至 [SoC](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC)。

## [`Leg2026-12`] — 2026-12-17

- **完成 `Leg v6` 全三核单核 Mizar Z7 (`xc7z020clg400-2`) 物理 FPGA 实板比特流编译与 JTAG `BSCANE2` 签核**：
  - `Radix-Embedded0` (1-Core M0, `STRICT_V6M=1`): `9,584` LUTs (`18.02%`), `2,622` FFs, `4` DSP48E1, `WNS +18.534 ns`, `Sig = 0xE600CAFE`, `CRC32 = 0xCBF43926`, 实板退休 `463,996` 条指令；
  - `Radix-Embedded0Plus` (1-Core M0+, `STRICT_V6M=1`): `11,385` LUTs (`21.40%`), `4,083` FFs, `4` DSP48E1, `WNS +18.534 ns`, `Sig = 0xE60BCAFE`, `VTOR`+`PMSAv6` MPU 越权恢复 `1/1`, 1 拍 `IOPORT` `0x3D005AA5`, 实板退休 `666,205` 条指令；
  - `Radix-Max0` (1-Core `MPCore` + 二级 MMU + L1 D$ + VFP): `42,138` LUTs (`79.21%`), `8,896` FFs, `6` DSP48E1, `WNS +18.388 ns`, `Sig = 0x114CCAFE`, `VA(0x80000000) = 0x5C00C0DE`, `SGI+PPI29 = 0x00010001`, `LDREX/STREX = 100/100`, `VFP FP32 = 0x44978000`, 实板退休 `750,142` 条指令。

---

## [`Leg2026-11`] — 2026-12-17

- **正式开源独立多核侦听控制互联 IP `LegSCU`（`cores/leg-scu/`）**：独立拆出可复用的 1–8 核 1 周期写穿 L1 D-Cache 侦听失效广播器与全局 `LDREX`/`STREX` 独占监视器，附带自检测试台、FuseSoC `.core` 与中/英/日三语 TRM；
- **正式开源 Cortex-A7 级受限双译 + 顺序部分双发核 `Radix-Max0Performance`（`cores/radix-max0-performance/`）**：完整 `Legv7Max` 指令集、96-bit 取指窗口、非对称受限双译 + 部分双发、`TTBR0/1` `VMSAv7` MMU、`VFPv3-D16`；QEMU `-cpu cortex-a7` 锁步 `99.9874%`（`23/26` 套 `100%`，单核热核 `1.560 IPC`），双核 SMP 集群 (`0xA702CAFE`，`2,791` 次部分双发) 100% 通过；
- **全系锁步与 OS/RTOS 系统级验收达成并合入 `LegVIC` 电平中断修复**：
  - `Leg v6` 全三核（`Radix-Embedded0` 双模式、`Radix-Embedded0Plus`、`Radix-Max0`）26/26 套 QEMU 逐指令锁步 **`100.0000%` 零差异**（`10,606` 条指令、`331,818` 次位级校验）；
  - 未修改原版 **FreeRTOS V11.1.0** 在 `Radix-Embedded0` (`STRICT_V6M=1`)、双核 `Radix-Embedded0Plus` (`VTOR`+MPU+1 拍 `IOPORT`) 与 4 核 `Radix-Embedded3` + `LegFabric-MC` 3/3 套 100% 通过；
  - 4 核 `Radix-Max0` 抢占式 **`LegSMP-OS`**（高半区 `0xC000_0000` + 8 线程 `MODE_USR` `ASID` + `375` 次抢占 + `473` 次跨核迁移 + 4KB `COW` + `4,540` 次 `LegSCU` 硬件侦听失效，`2.962` 集群 IPC）100% 通过。

---

## [`Leg2026-10`] — 2026-12-17

- **`ARM11 MPCore` 级多核应用处理器正式纳入 `Leg Radix` 统一命名规范：`Radix-Max0`**：
  - 核心目录与模块全面迁移为 [`cores/radix-max0/`](./cores/radix-max0/)（`radix_max0_core.sv`、`radix_max0_cluster.sv`、`radix_max0_a32_decoder.sv`、FuseSoC `leg:radix:max0:1.0.0`），并提供向后兼容别名包装；
  - 中/英/日三语技术参考手册升级为 `RADIX_MAX0_TECHNICAL_REFERENCE_MANUAL.{md,en.md,ja.md}`，同步更新全仓链接与工作组主页。

---

## [`Leg2026-9`] — 2026-12-17

- **正式开源发布多核一致性互联 IP `LegFabric-MC`（完成 `Radix-Embedded3` 2–4 核集群验证）及基于 `Leg v7` 向下兼容超集底座设计的 `Leg v6` 全系列核心（`Radix-Embedded0` M0 · `Radix-Embedded0Plus` M0+ · `Radix-Max0`）**：
  - **[`cores/leg-fabric-mc/`](./cores/leg-fabric-mc/)（2..8 核共享一致性互联与 2/3/4 核 `Radix-Embedded3` SMP 集群）**：实现零等待多口取指、4 体轮转交织纯 `RAM64M` 分布式共享 SRAM（含同拍跨核写后读字节前递）、全局硬件 `LDREX`/`STREX` 独占监视器、32 路硬件原子自旋锁、IPI 核间门铃中断矩阵与从核启动释放控制器；2 核（`1.609 IPC`）、3 核（`2.445 IPC`）、4 核（`3.298 IPC`）`Radix-Embedded3` 集群一次通过全部同步与归约校验（`0x4D435041`）；
  - **[`cores/radix-embedded0/`](./cores/radix-embedded0/)（`Leg v6` / `Legv6Embedded` M0 系列 MCU）**：`CPUID = 0x4C06_C200`，3 级顺序管线（`0.807 IPC`），高 2 位 `0xC0` 优先级 32-IRQ `LegVIC`，同时通过 `Leg v7` 向下兼容模式与严格 `v6-M` 模式验证（`0xE600CAFE`）；
  - **[`cores/radix-embedded0plus/`](./cores/radix-embedded0plus/)（`Leg v6` / `Legv6Embedded` M0+ 系列单/双核 MCU）**：`CPUID = 0x4C06_C601`，**2 级零气泡流水线**（单核 `0.977 IPC`，双核集群 **`1.906 IPC`**）、SRAM 动态可重定位 `SCB->VTOR`、**单周期直连 `IOPORT` (`0xD000_0000` 原子 `SET`/`CLR`/`XOR`)**、**8 区硬件 `PMSAv6` MPU** 以及 RP2040 级**双核 `Radix-Embedded0Plus` + `LegFabric-MC` SoC**（`0xE60BCAFE`）；
  - **[`cores/radix-max0/`](./cores/radix-max0/)（`Leg v6` / `Legv6SMP` `ARM11 MPCore` 形态 1–4 核硬件缓存一致 SMP 集群）**：`MIDR = 0x4C0F_B024`，集成 `PERIPHBASE = 0x1F00_0000` 私有内存区（**`LegSCU` 跨核 L1 D-Cache 写侦听失效广播器 + 4 核全局独占监视器**、**`LegDIC` 三维 `SGI 0..15` / `PPI #29` / `SPI 32..63` 分布式中断控制器**、每核私有定时器与 64-bit 全局定时器）、二级硬件 `VMSAv6/v7` MMU 页表遍历与 32 寄存器硬件 VFP（含 `VCVT.F32.S32/U32`），`-mcpu=mpcore -mfpu=vfp -O2` 4 核 SMP 实测 **`2.706` 集群 IPC**、1,813 次跨核缓存行侦听失效零陈旧读（`0x114CCAFE`）。

---

## [`Leg2026-8`] — 2026-12-17

- 同步上游 `Leg v7` 指令集架构规范命名，将硬实时 Profile 标识统一升级为全称 **`Legv7Realtime`**（对应 `Leg Radix` 家族核心 **`Radix-RT4`**）。

---

## [`Leg2026-7`] — 2026-12-17

- **正式开源发布 `Radix-RT4` 与 `Radix-Max9` 全套处理器 IP 核、Zynq DDR3 Linux SoC 及三语技术参考手册（`Leg Radix` 三核家族全员开源完成）**：
  - **[`cores/radix-rt4/`](./cores/radix-rt4/)（`Legv7Realtime` 顺序双发射硬实时核）**：发布 `radix_rt4_core.sv` / `rt4_core.sv`、单周期 `ITCM`/`DTCM` 参考 SoC `rt4_soc.sv`、自检测试台 `tb_rt4.sv` / `tb_rt4_accept.sv`、四关硬实体验收源码、FuseSoC 描述文件 `leg_radix_rt4.core` 及中/英/日《Radix-RT4 技术参考手册》（[`RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md`](./cores/radix-rt4/docs/RADIX_RT4_TECHNICAL_REFERENCE_MANUAL.md)）；
  - **[`cores/radix-max9/`](./cores/radix-max9/)（`Legv7Max` 乱序双发射应用核 + Zynq `S_AXI_HP0` Linux SoC）**：发布紧耦合单芯片乱序核心 `radix_max9_core.sv` / `max9_core.sv`（Mizar Z7 实板 `1.918 IPC`）与多周期总线握手的完整 **Zynq `S_AXI_HP0` 64MB DDR3 Linux SoC**（[`linux_soc/`](./cores/radix-max9/linux_soc/)：含 `max9_zynq_linux_soc.sv`、Vivado BD 脚本、主线 Linux 设备树 `legv7_max9_zynq.dts`、内核级 VMM + `/init` + `COW` + `FPEXC.EN` 惰性 VFP 验收固件与测试台）及中/英/日《Radix-Max9 技术参考手册》（[`RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md`](./cores/radix-max9/docs/RADIX_MAX9_TECHNICAL_REFERENCE_MANUAL.md)）。

---

## [`Leg2026-6`] — 2026-12-17

- 更新 **`Radix-RT4`** 四关硬实体验收全部通过数据：7 模式分组寄存器 `2,865` 次异步 `FIQ` 嵌套零串扰、CP15 8 区 `PMSAv7` MPU 正反向故障与恢复 `9/9` 通过、官方 CoreMark `A32` **`3.9183 CoreMark/MHz`** / `T32` **`3.7447 CoreMark/MHz`**（CRC 验证通过）、未修改 FreeRTOS V11.1.0 `GCC/ARM_CRx_No_GIC` (`-marm` 内核 + `-mthumb` 任务) 通过、`10,511` 次 `FIQ` 响应延迟 `1~10` 拍。

---

## [`Leg2026-5`] — 2026-12-17

- 更新 **`Radix-Max9`** Mizar Z7 (`xc7z020clg400-2`) 物理硅片 JTAG 实测通过（`51,549` Slice LUT `96.90%`，`WNS +18.011 ns`，`0xA909CAFE`，实板硬件计数器 **`1.918 IPC`**）及 Zynq `S_AXI_HP0` 64MB DDR3 Linux 内核级虚拟内存与用户态 `/init` 闭环通过（`0x4C4E5839`）看板数据。

---

## [`Leg2026-4`] — 2026-12-17

- **全系处理器核正式启用 `Leg Radix` 家族命名**（对标上游 `Leg` 指令集架构层）：
  - 三大核心统一命名为 **`Radix-Embedded3`**（`Legv7Embedded`）、**`Radix-RT4`**（`Legv7Realtime`）与 **`Radix-Max9`**（`Legv7Max`）；
  - 升级已发布核心路径至 [`cores/radix-embedded3/`](./cores/radix-embedded3/)，新增原生 `radix_embedded3_core.sv` 顶层模块封装与 FuseSoC 包定义 `leg-risc:radix:embedded3:2026.4`；
  - 同步升级中/英/日《Radix-Embedded3 处理器技术参考手册与集成指南》（[`RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md`](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md)）。

---

## [`Leg2026-3`] — 2026-12-17

- **正式开源发布 `Radix-Embedded3` (`Legv7Embedded`) 32 位微控制器 IP 核**（[`cores/radix-embedded3/`](./cores/radix-embedded3/)）：
  - **厂商中立 SystemVerilog-2012 核心与双参考 SoC**：`embedded3_core.sv`、`legv7_pkg.sv`、`legv7_t32_decoder.sv`、`legv7_a32_decoder.sv`、`legv7_alu_shifter.sv`、极简裸机基准封装 `embedded3_soc.sv` 及完整 FreeRTOS 微控制器参考系统 `embedded3_mcu_soc.sv`（16KB 奇偶双体 ROM + 16KB 零等待 SRAM + 双硬件自动重载定时器 + 32 字遥测邮箱）；
  - **QEMU 11.1.0 逐指令锁步边界闭环修复**：合入 `LSR/ASR #32` 与 `RRX` 立即数移位边界、`SMULL` 64 位有符号高字扩展以及 `MRS Rd, APSR/xPSR` 的 `EPSR.T` 读零规范；
  - **未修改版 FreeRTOS V11.1.0 (`GCC/ARM_CM3/port.c`) 实板与仿真套件**：提供裸机自检测试台 `tb_embedded3.sv`（`0xE303CAFE`，`0.879 IPC`）、FreeRTOS 三任务抢占 + 3 层嵌套中断测试台 `tb_emb3_freertos.sv`（`0x50415353`，`14/14` 检查通过）以及 Mizar Z7 (`xc7z020clg400-2`) 综合与 JTAG 实时回读 Tcl 脚本；
  - **撰写并发布中/英/日《Radix-Embedded3 处理器技术参考手册与集成指南 (TRM)》**：[`RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md`](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.md) · [`.en.md`](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.en.md) · [`.ja.md`](./cores/radix-embedded3/docs/RADIX_EMBEDDED3_TECHNICAL_REFERENCE_MANUAL.ja.md)。

---

## [`Leg2026-2`] — 2026-12-17

- 新增中文（[`README.md`](./README.md)）、英文（[`README.en.md`](./README.en.md)）与日文（[`README.ja.md`](./README.ja.md)）三语架构与实板验收看板文档。

---

## [`Leg2026-1`] — 2026-12-17

- 建立 **Leg RISC Open Source Project** 独立原生净室处理器 IP 核仓库 `Leg-RISC-Open-Source-Project-IP`，与上游指令集规范仓 [`Leg-RISC-Open-Source-Project-ISA`](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-ISA) 解耦。
- 发布 `Radix-Embedded3`、`Radix-RT4`、`Radix-Max9` 三颗净室核心架构规格与 Mizar Z7 (`xc7z020-2`) 实板验收看板；RTL 代码按验收门禁流程在本地完成全套硬件与 OS 验收签收后推入。
