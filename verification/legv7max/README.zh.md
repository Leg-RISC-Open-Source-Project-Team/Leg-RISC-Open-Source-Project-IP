[English](./README.md) · **简体中文**

# Legv7Max · XSIM + QEMU

[乱序访存与接口](LSU.md) · [CoreMark 与 TAGE 实测](benchmark/)

在 IP 仓库根目录运行。需要 Python 3.9+、Arm GNU Embedded、QEMU system-arm 和 Vivado Simulator。工具须在 PATH 内。

```bash
LEG_RANDOM=1 python verification/legv7max/run.py
```

| 型号 | 译码上限 | 实测单周期最大发射 | 退休上限 | 1,024 条独立 ADD | 逐指令一致 |
|---|---:|---:|---:|---:|---:|
| Max0Plus | 1 | 1 | 1 | 1,024 拍 | 54,156 / 54,156 |
| Max9Performance | 2 | 4 | 2 | 512 拍 | 54,287 / 54,287 |
| Max9Ultra | 4 | 6 | 4 | 256 拍 | 54,287 / 54,287 |

## 如何读结果

- Max9Performance / Max9Ultra 各跑 51 组（含 `fp64`/`fp64_flags`/`fp64_mem`/`fp64_alias`，54,287 条）；Max0Plus 跑其中 47 组（54,156 条）；首发 Max9 的 16 项 ROB 版本跑其中 33 组（50,202 条）。LEG_RANDOM=1 增加 16 组固定种子的 A32 / Thumb-2 随机运算与混合宽度访存，以及进位标志循环。QEMU `cortex-a9` 提供共同的 32 位指令参考。比较初态、每步执行地址、R0–R15、CPSR、S0–S31、FPSCR、轨迹长度与终止地址。多退休包的中间状态由 ROB 重建，末条直接读取架构状态。
- `peak` 包含 1,088 条独立加法。跳过至少 32 条预热指令后测量 1,024 条。完整程序分别耗时 1,088、547、275 拍。此处无外部访存等待，不能换算为应用性能。
- `ports` 让乘法结果唤醒多个消费者，Ultra 同拍选出 4 条整数运算、1 条乘法和 1 条队首加载。发射计数包括推测执行。退休计数只统计提交的指令。
- `pattern` 覆盖交替分支与循环退出。Max9Performance 记录 192 条 A32 直接分支、7 次重定向与 1 次带标签表匹配；Max9Ultra 因 4 宽推测窗口更深，记录 40 次重定向与 61 次带标签匹配。样本不足以评估通用命中率。预取按成功填充和使用缓存首字的派发包分别计数。
- 其余程序覆盖依赖链、分支、访存、乘法、Thumb 和 VFP。每组结束后逐字节比较 4 KiB 向量区与 256 KiB RAM，并记录 CRC32。

[本次结果](results.json) · [测试程序](run.py) · [比较器](compare.py)

新的运行记录保存在 `build/` 下。仅重比已有轨迹可执行 `python verification/legv7max/run.py check`。

[mix.c](mix.c) 用 Arm GCC `-O2` 编译。每种模式执行 64 轮无符号运算。Max0Plus 均为 458 拍。两款大核 A32 均为 458 条，Performance 用 334 拍，Ultra 用 333 拍，Thumb-2 为 458 条 / 457 拍（1.00 IPC）。Ultra 四宽派发分别为 15/332 和 0/392，含推测包。编译器版本会影响指令选择。这是短循环，不代表 CoreMark 分数。

## A32 与 Thumb 回归

| 用例 | 检查点 |
| --- | --- |
| v7_order · v7_excl | DMB / DSB ISH、ISB、字节与半字独占访问 |
| v7_pair · v7_stack | LDRD / STRD 双字及基址写回、VMSR / VMRS、VABS、VPUSH / VPOP 与 SP |
| v7_ext · v7_mac | 扩展与旋转、REV16、REVSH、RBIT、MLS、UMLAL、SMLAL |
| v7_dsp · v7_it | SMULxy、SMLAxy 与粘滞 Q 位，Thumb IT 后的条件 BX |
| fp64 · fp64_flags · fp64_mem · fp64_alias | 完整 IEEE-754 VFPv3-D16（FP32/FP64 乱序算术、旁路 Radix-16 VDIV/VSQRT、VCVT/VCVTR、4 种舍入模式与 5 位粘滞 FPSCR、CP11 VLDR/VSTR/VLDM/VSTM/VPUSH/VPOP，以及 8 字节 `[addr, addr+7]` 跨宽度 Store-Load 别名与未就绪基址严格阻塞验证） |

## ROB 与异常

`fill` 连续执行 192 次加载。两款大核必须分别占满 32 和 64 项并完成回绕。
`page` 从页末 8 字节开始，检查 Ultra 跨页时的降宽。`line` 用四条 ADD 跨越 16 B 边界，同时检查 RAW 和 WAW。`slot4` 要求第四槽为分支时退回双宽。`mixed`、`switch`、`patch` 覆盖条件执行、寄存器依赖、指令集切换和写入代码后的 DSB / ISB。

每款大核另跑 11 个 RTL 定向用例。保留编码、SVC 和数据中止分别放在对齐组的第 2、3、4 个字，前置加载先填满 ROB。串行指令需要等待队列排空，不能据此推断四条指令在同一个包里同时进入 ROB。另测满 ROB 拉高 IRQ 后排空、一级描述符无效时的取指中止。检查 LR、SPSR、重命名表、ROB 和错误路径写入。MMU 打开时禁止预取请求。异常测试独立于 QEMU 锁步。

## 分支和访存

两款大核各执行 4,096 轮 xorshift32 和条件分支（8,192 条直接分支）。Max9Performance 为 2,071 次重定向、4,082 次标签匹配（49.83%，4/12/36 位表 725 / 3,340 / 17 次），2,070 个间隔共 4,140 拍无退休（平均 2.00 拍）；Max9Ultra 为 2,046 次重定向、4,091 次标签匹配（49.94%，4/12/36 位表 1,052 / 3,024 / 15 次），2,045 个间隔共 4,090 拍无退休（平均 2.00 拍）。详见 [stress.json](stress.json)。

`memory` 有 122 条指令，含 96 次读写。仅让队首访存等待，其他流水线仍可执行。两核结果相同，所有延迟配置都复查逐步状态和内存。此模型未实现 AXI 总线或 DDR 时序。

| 每次额外等待 | 总周期 | IPC |
|---|---:|---:|
| 0 | 123 | 0.992 |
| 10 | 1,083 | 0.113 |
| 30 | 3,003 | 0.041 |
| 60 | 5,883 | 0.021 |
| LFSR 0–63 | 3,102 | 0.039 |

## XC7Z020 单核综合

Vivado 2026.1，`xc7z020clg400-2`，独立核 OOC。下表为综合后估算，10 ns 约束下均未收敛。Plus 的 LUT 用量下降 49.1%，同一器件按 LUT 只能容纳一核，尚未计入系统互联和存储控制器。

| 配置 | LUT | FF | BRAM | DSP | WNS (ns) |
|---|---:|---:|---:|---:|---:|
| Max0Performance | 75,078 | 8,082 | 0 | 6 | −166.748 |
| Max0Plus | 38,210 | 5,026 | 0 | 6 | −158.639 |

在空构建目录中运行 `vivado -mode batch -source /path/to/synth.tcl -tclargs plus`。基线用 `baseline`，大核可指定 `performance` 或 `ultra` 并追加器件型号。Plus 的综合目录可继续运行 [route_plus.tcl](route_plus.tcl)。

Max0Performance 的历史 Cortex-A7 锁步结果单独见 [26 套明细](cortex_a7.json)，不计入上表三款核的 Cortex-A9 指令数。

## Max0Plus 双核仿真

克隆 [SoC](https://github.com/Leg-RISC-Open-Source-Project-Team/Leg-RISC-Open-Source-Project-SoC/tree/9dcb3acbadab21dad57a11502d2ad95bb55d0920/socs/radix-max0-performance) 后运行 `python verification/legv7max/plus_smp.py /path/to/SoC`。脚本只在构建目录内将原集群的核替换为 Max0Plus，保留原固件和判定条件。

XSIM 实测签名 `0xA702CAFE`，LDREX/STREX 600/600，4 KiB COW 触发 1 次，监听 6 次，页表遍历 16 次。两核分别执行 9,354 和 5,252 条指令，合计 9,490 拍，集群 IPC 1.539。两核双发射数均为零。

以下为浮点输入寄存器改动前的历史结果。Plus 以 200 ns 约束完成布局布线，44,581 条可布线网络全部完成，布线错误为零。使用 37,879 LUT、5,026 FF、6 DSP 和 0 BRAM。寄存器间最差建立裕量 −7.050 ns，保持裕量 +0.143 ns。关键路径从 PC 到 VFP 寄存器，数据路径 207.047 ns 中布线占 158.787 ns。按建立裕量推算约 4.83 MHz，5 MHz 未收敛。OOC 未约束板级 I/O，不能据此认定上板频率。
