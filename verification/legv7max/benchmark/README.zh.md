[English](./README.md) · **简体中文**

# CoreMark 与 TAGE

同一份 A32 镜像，XSIM 零等待 RAM，默认访存配置。每核计时区均退休 295,635 条指令。

| 核 | 单轮周期 ↓ | IPC | 迭代/s/MHz 估算 ↑ |
| --- | ---: | ---: | ---: |
| Max0Plus | 308,830 | 0.957 | 3.238 |
| Max9Performance | 206,467 | 1.432 | 4.843 |
| Max9Ultra | 186,669 | 1.584 | 5.357 |

Arm GCC 14.2.1，`-O2 -marm -march=armv7-a -mtune=cortex-a9 -mfloat-abi=soft`。三核使用同一份镜像，包含 SMULBB、SMLABB、UXTH 和 Thumb 除法例程。性能种子 0、0、0x66，数据集 2,000 B。计时从 start_time 写入 1 到 stop_time 写入 2。五项 CRC 依次为 `e9f5 e714 1fd7 8e3a e714`。估算值取一百万除以单轮周期，未达到正式 CoreMark 的 10 秒要求。

## 长历史预测

单一分支地址，前半周期跳转、后半周期不跳转。每组预热 4,096 次，再测 65,536 次。直接调用共享预测器的 RTL 查询和训练逻辑，避开 BTB 和流水线影响。

| 周期 | 基础表误判 | TAGE-SC-L 误判 | 192 位表提供预测 |
| ---: | ---: | ---: | ---: |
| 4 | 49,152 | 0 | 0 |
| 12 | 21,846 | 0 | 0 |
| 32 | 8,192 | 0 | 0 |
| 64 | 4,096 | 0 | 0 |
| 96 | 2,730 | 0 | 683 |
| 192 | 1,366 | 0 | 683 |
| xorshift32 | 32,776 | 32,894 | 3 |

随机输入的准确率只有 49.84%。[各表计数](tage.json) 表示由哪张表提供预测，不能直接当成正确率。

## 复现

从 IP 根目录运行。需要 Python 3、Arm GCC 和 Vivado XSIM。

```sh
git clone https://github.com/eembc/coremark.git ../coremark
git -C ../coremark checkout 96a71e474305e2ba177bcc5427a46f5429582bc8
python verification/legv7max/benchmark/build.py ../coremark
python verification/legv7max/benchmark/sim.py plus
python verification/legv7max/benchmark/sim.py performance
python verification/legv7max/benchmark/sim.py ultra
python verification/legv7max/benchmark/tage.py
```

设置 `LEG_STRICT=1` 启用严格复测。检查 GCC 14.2.1 默认镜像的 SHA-256、实际加载的 hex、退休数、五项 CRC 与基线周期。仅接受全新编译的零等待或带 ID 读口配置，任一项失败即报错。

设置环境变量 `LEG_OOO=1` 后重新跑两款 Max9，可用带 ID 的读口检查 CRC。这个模型按请求次序循环设置 3、4、5、6 拍读延迟，避免 ID 位宽影响延迟，单拍最多返回一个字。仅适用于 [LSU 测试](../LSU.md) 指定的 RAM 区域。

| 乱序读回归（`-march=armv7-a`） | 单轮周期 | 总读请求 | 完整转发 | 部分转发 | 冲刷后丢弃 | CRC |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Max9Performance | 402,465 | 60,591 | 262 | 631 | 2,710 | 5/5 |
| Max9Ultra | 397,577 | 61,360 | 287 | 637 | 3,463 | 5/5 |

### 相同延迟下的基线复测

同一份 Armv7-A 镜像，计时区退休 295,635 条。基线为 `5c44907`，仅将延迟改为与本版相同的请求序列。两版均通过五项 CRC。

| 核 | 基线周期 | 本版周期 | 本版 IPC | DSB 命中率变化 |
| --- | ---: | ---: | ---: | ---: |
| Max9Performance | 402,465 | 402,465 | 0.735 | 64.53% → 69.04% |
| Max9Ultra | 399,255 | 397,577 | 0.744 | 85.51% → 89.50% |

下表从复位后累计到仿真结束。各列可重叠，不能相加得到损失周期。LSU 扫描停止包含正常选中一次访存后的停止。

| 核 | ROB 满 | MSHR 满 | 写缓冲满 | 首槽发射队列拒绝 | LSU 扫描停止 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Max9Performance | 193,057 | 230 | 122 | 116 | 343,776 |
| Max9Ultra | 95,961 | 0 | 21 | 56,747 | 350,536 |

Ultra 的 8 项 MSHR 在定向压力下全部占满，CoreMark 中没有满过。该负载更值得关注发射队列的阻塞。

### Dhrystone 2.1

Arm GCC 14.2.1，A32，`-O2`，零等待 RAM，100 轮。移植层替换计时与输出，保留原始循环，退出前核对全局变量、记录、数组、字符串和局部变量。此处仅报告仿真周期。

| Max0Plus | Max9Performance | Max9Ultra |
| ---: | ---: | ---: |
| 58,104 | 46,857 | 43,717 |

```sh
git clone https://github.com/sifive/benchmark-dhrystone.git ../dhry
git -C ../dhry checkout 0ddff533cc9052c524990d5ace4560372053314b
python verification/legv7max/benchmark/dhry.py ../dhry ultra
```

### 硬浮点双精度 N-Body（`VFPv3-D16`）

Arm GCC 14.2.1，A32，`-O2 -march=armv7-a -mfpu=vfpv3-d16 -mfloat-abi=hard -fno-math-errno`（静态含 116 条 VFP 指令、0 处软浮点 `__aeabi_d*` 调用），标准 5 天体太阳系双精度积分 500 步（计时区 258,260–258,264 条指令）。三核初/末轨道能量与 IEEE-754 双精度参考 **0-ULP 逐位一致**（`e0=0xbfc5a441459acc23`，`e1=0xbfc5a27f56d24110`，`FPSCR=0x00000010`）。

接入 **FP64 乱序流水执行 + 64 位 `vrat_hi` 重命名 + 旁路 Radix-16 `VDIV`/`VSQRT`（FP64 14 拍 / FP32 7 拍，`CDB4`）+ 8 项 Store 地址消歧（完整 8 字节 `[addr, addr+7]` 重叠判冲与未就绪旧 Store 严格阻塞）** 后，三档性能全面拉开：

| 核 | 优化前（Leg2026-26） | 优化后（Leg2026-27） | 提速 | 本版 IPC |
| --- | ---: | ---: | ---: | ---: |
| Max9 (16 ROB) | 1,883,095（0.137 IPC） | **909,410** | **2.07×** | **0.284** |
| Max9Performance (32 ROB, 2-wide) | 1,872,626（0.138 IPC） | **312,336** | **6.00×** | **0.827** |
| Max9Ultra (64 ROB, 4-wide) | 1,872,624（0.138 IPC） | **252,086** | **7.43×** | **1.024** |

```sh
python verification/legv7max/benchmark/nbody.py ultra
```

### 同口径开源 RISC-V（OpenHW CVA6）实测对比

同一份未修改 CoreMark `96a71e47`（性能种子 `0, 0, 0x66`，数据集 2,000 B，GCC 14.2 `-O2`，五项 CRC 均为 `e9f5 e714 1fd7 8e3a e714`），统一使用 **1 拍同步 SRAM**（Max9 为 `LEG_SYNC=1`，CVA6 为 `tb_cva6_obi.sv` OBI 1.6 同步 SRAM，均含同拍写优先前递）。CVA6 固定在 `openhwgroup/cva6@bc70d82d`，由 xPack RISC-V GCC 14.2.0-3 编译并在 Verilator 5.54 下跑完（详见 [rv_ref/README.md](rv_ref/README.md)）：

| 核 | 架构 / 指令集 | 1 拍同步 SRAM 周期 ↓ | 退休指令 | IPC | CoreMark/MHz 估算 ↑ | CRC |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| OpenHW CVA6 `cv32a60x`（1 宽） | `rv32im` | 403,903 | 313,790 | 0.777 | 2.476 | 5/5 |
| OpenHW CVA6 `cv32a60x`（1 宽） | `rv32im_zba_zbb` | 395,539 | 303,041 | 0.766 | 2.528 | 5/5 |
| OpenHW CVA6 `cv32a60x`（1 宽） | `rv32imc_zba_zbb` | 367,395 | 303,041 | 0.825 | 2.722 | 5/5 |
| OpenHW CVA6 `profile_perf32_obi`（2 宽） | `rv32im` | 271,513 | 313,790 | 1.156 | 3.683 | 5/5 |
| OpenHW CVA6 `profile_perf32_obi`（2 宽） | `rv32im_zba_zbb` | 267,293 | 303,041 | 1.134 | 3.741 | 5/5 |
| OpenHW CVA6 `profile_perf32_obi`（2 宽） | `rv32imc_zba_zbb` | 250,169 | 303,042 | 1.211 | 3.997 | 5/5 |
| **Max9Performance**（2 宽乱序，`LEG_SYNC=1`） | `armv7-a`（A32） | **226,990** | 295,635 | **1.302** | **4.405** | 5/5 |
| **Max9Ultra**（4 宽乱序，`LEG_SYNC=1`） | `armv7-a`（A32） | **220,212** | 295,635 | **1.342** | **4.541** | 5/5 |

> **诚实口径说明**：同频周期维度下，`Max9Performance` 较 2 宽 `CVA6 profile_perf32_obi` 领先 **+19.6%**（`rv32im`）/ **+17.8%**（`rv32im_zba_zbb`）/ **+10.2%**（`rv32imc_zba_zbb`），`Max9Ultra` 领先 **+21.4% / +13.6%**。但 OpenHW CVA6 是已完成量产流片与时序收敛的 6 级核（XC7Z020 上可达 ~50–100+ MHz 且可跑完整 Sv32 Linux），而 Max9Performance / Max9Ultra 当前优先打磨微架构 IPC，尚未完成高频 FPGA 深度切拍与物理寄存器堆拆离，因此本表仅对比同口径单周期微架构效率，不代表实板绝对频率或面积结论。`NaxRiscv`（`9f452d50`）仅在 [rv_ref/](rv_ref/) 中固定源码提交供后续 Scala/SpinalHDL 生成，本文不声称任何 NaxRiscv RTL 跑分。

## 硬件除法（`leg_fast_div`）与脏环境实测

Max 系列在默认 `PATENT_EPOCH=2026` 下已放开 A32/Thumb-2 `SDIV`/`UDIV`，并接入参考 RISC-V（CVA6 / Rocket / XiangShan）思路设计的模块化 Radix-4 + CLZ 前导零跳过硬件除法器 `cores/radix-max9/rtl/leg_fast_div.sv`：

- 1 拍快速路径：除数为 0、`|a| < |b|`、任意 2 的幂（含 `±1` 与 `INT_MIN / -1`）；
- 尾零提前退出：迭代中余数与剩余移位位同时归零时立即左移收尾（如 `0xC0000000 / 3` 仅 2 拍）；
- 独立单元 `tb_fast_div`（2,455 组有/无符号全边界与随机向量）：均值 **6.62 拍**，最差 **17 拍**（原 radix-2 为 32 拍）；`base`/`performance`/`ultra` 端到端 A32 + Thumb-2 `divide.py`（520 组）全通过。

**历史数据（Leg2026-25）**　下表按 ID 设置延迟，仅供追溯。当前版本见上表。

使用同一份未修改 CoreMark 源码改用 `-march=armv7ve -mtune=cortex-a7`（GCC 14.2.1 发出 3 处原生 `udiv`、0 处 `__aeabi_uidiv`，计时区 296,254 条指令），在三类访存环境下与默认镜像实测对比：

| 核与环境 | 镜像 | 单轮周期 ↓ | IPC | CoreMark/MHz 估算 ↑ | 分支重定向 / 总分支 | DSB 命中率 | CRC |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Max0Plus · 零等待 RAM | `armv7-a` | 308,830 | 0.957 | 3.238 | — | — | 5/5 |
| Max0Plus · 零等待 RAM | `armv7ve` | 309,239 | 0.958 | 3.234 | — | — | 5/5 |
| Max9Performance · 零等待 RAM | `armv7-a` | 207,697 | 1.423 | 4.815 | 2,088 / 61,636 (3.39%) | 63.5% | 5/5 |
| Max9Performance · 零等待 RAM | `armv7ve` | 207,419 | 1.428 | 4.821 | 2,068 / 61,586 (3.36%) | 63.1% | 5/5 |
| Max9Ultra · 零等待 RAM | `armv7-a` | 190,093 | 1.555 | 5.261 | 2,604 / 61,636 (4.22%) | 79.9% | 5/5 |
| Max9Ultra · 零等待 RAM | `armv7ve` | 191,728 | 1.545 | 5.216 | 2,956 / 61,586 (4.80%) | 79.1% | 5/5 |
| Max9Performance · `LEG_SYNC=1`（1 拍同步 SRAM） | `armv7-a` | 229,769 | 1.287 | 4.352 | 2,184 / 61,636 (3.54%) | 60.0% | 5/5 |
| Max9Performance · `LEG_SYNC=1`（1 拍同步 SRAM） | `armv7ve` | 231,369 | 1.280 | 4.322 | 2,649 / 61,586 (4.30%) | 61.4% | 5/5 |
| Max9Ultra · `LEG_SYNC=1`（1 拍同步 SRAM） | `armv7-a` | 226,762 | 1.304 | 4.410 | 2,801 / 61,636 (4.54%) | 81.5% | 5/5 |
| Max9Ultra · `LEG_SYNC=1`（1 拍同步 SRAM） | `armv7ve` | 227,121 | 1.304 | 4.403 | 2,930 / 61,586 (4.76%) | 81.0% | 5/5 |
| Max9Performance · `LEG_OOO=1`（3–6 拍乱序读口） | `armv7-a` | 455,525 | 0.649 | 2.195 | 2,833 / 61,636 (4.60%) | 66.9% | 5/5 |
| Max9Performance · `LEG_OOO=1`（3–6 拍乱序读口） | `armv7ve` | 451,832 | 0.656 | 2.213 | 2,876 / 61,586 (4.67%) | 66.6% | 5/5 |
| Max9Ultra · `LEG_OOO=1`（3–6 拍乱序读口） | `armv7-a` | 453,360 | 0.652 | 2.206 | 3,280 / 61,636 (5.32%) | 87.2% | 5/5 |
| Max9Ultra · `LEG_OOO=1`（3–6 拍乱序读口） | `armv7ve` | 447,522 | 0.662 | 2.235 | 3,500 / 61,586 (5.68%) | 86.5% | 5/5 |

## 脏环境 / 实际任务负载：Max 系列 vs Cortex-A5 / A7 / A9 / A17

下表综合上述 XSIM 脏访存/分支压测实测数据与 ARM 官方 32 位 ARMv7-A 核公开参考范围（Cortex-A5/A7/A9/A17 数值为常见 EEMBC / 社区 GCC `-O2` 区间，实际受编译器、L1/L2 容量和 DDR 时序影响）：

| 维度 | Cortex-A5 | Cortex-A7 | Cortex-A9 | Cortex-A17 | Max0Plus | Max9Performance / Ultra |
| --- | --- | --- | --- | --- | --- | --- |
| 执行方式 / 译码宽 | 顺序 1 宽 | 顺序部分 2 宽 | 乱序 2 宽 | 乱序 2 宽多发射 | 顺序 1 宽 | 乱序 2 宽 / 4 宽（`rat_hi` 基址解耦 + 非队首 Load + SB 前递） |
| 硬件 `SDIV`/`UDIV` | 无 | 有（早期退出） | 无 | 有（Radix-4） | 有 | 有（`leg_fast_div`，1–17 拍，均 6.62 拍） |
| 分支预测与误预测代价 | 轻量 BTB/BHT，~6–8 拍 | 2 级动态 + RAS，~8 拍 | GHB + 4K BTB + RAS，~8–11 拍 | 改进两级 + RAS，~11–13 拍 | 静态/轻量 | 192 位 TAGE-SC-L + 256 项 BTB + Loop + RAS，实测误预测平均 ~2 拍 |
| CoreMark/MHz（理想 L1/零等待） | ~2.1–2.5 | ~2.5–3.2 | ~3.4–4.15 | ~4.5–4.8 | 3.24（零等待） | **4.84**（Perf）/ **5.36**（Ultra） |
| 脏访存 CoreMark/MHz | L1 缺失后快速受阻 | 顺序停顿明显 | 4 路 LFB 掩盖部分延迟 | 非阻塞 LSU + L2 预取抗延迟强 | 仅测零等待 | `LEG_SYNC=1`: **4.41 / 4.54**；`LEG_OOO=1`（全读走 3–6 拍总线）: **2.49 / 2.52** |
| 高等待态访存（`memory` 96 次访存） | 顺序线性停顿 | 顺序线性停顿 | 非阻塞读可重叠部分缺失 | 高 MLP（多在途缺失并行） | 0 等待 122 拍 | 0/10/30/60/LFSR 等待：123 / 1,083 / 3,003 / 5,883 / 3,102 拍（IPC 0.992→0.021） |
| 诚实短板定位 | 最低功耗定位 | 顺序核受限 | 无硬件除法、L1 缺失敏感 | 较深流水、面积较大 | 单发射、无乱序 | 分支重定向仍为退休冲刷（Ultra 4 宽推测在控制密集路径略增错路冲刷）；`LEG_OOO=1` 单字回读口在全读 3–6 拍延迟下仍受限于单端口回传带宽 |

读请求、转发和丢弃统计覆盖整个仿真。历史测试中两核可用 ID 范围不同，读延迟分布也不同。开启前/后变址 `mem_wb` 乱序访存后，`LEG_OOO=1` 将约 18.6k 条 `mem_wb` Load 从原先的队首零等待旁路全部纳入真实的 3–6 拍带 ID 乱序读口（总读请求由 41.7k 增至 60.4k，部分转发增至 634–635 次），周期仅微增 <1%，证明在途乱序读队列基本吞下了这批新增慢读延迟；另用 STRB、STRH 和 LDR 的定向用例检查字节合并。
