# CoreMark 与 TAGE

同一份 A32 镜像，XSIM 零等待 RAM，默认访存配置。每核计时区均退休 315,176 条指令。

| 核 | 单轮周期 ↓ | IPC | 迭代/s/MHz 估算 ↑ |
| --- | ---: | ---: | ---: |
| Max0Plus | 328,161 | 0.960 | 3.047 |
| Max9Performance | 401,935 | 0.784 | 2.488 |
| Max9Ultra | 401,835 | 0.784 | 2.489 |

Arm GCC 14.2.1，`-O2 -marm -march=armv5t -mtune=cortex-a9 -mfloat-abi=soft`。三核使用相同的指令子集。直接面向 v7-A 编译时遇到 SMULBB 和 UXTH 兼容性问题。性能种子 0、0、0x66，数据集 2,000 B。计时从 start_time 写入 1 到 stop_time 写入 2。五项 CRC 依次为 `e9f5 e714 1fd7 8e3a e714`。估算值取一百万除以单轮周期，未达到正式 CoreMark 的 10 秒要求。

## 长历史预测

单一分支地址，前半周期跳转、后半周期不跳转。每组预热 4,096 次，再测 65,536 次。直接调用共享预测器的 RTL 查询和训练逻辑，避开 BTB 和流水线影响。

| 周期 | 基础表误判 | TAGE 误判 | 96 位表提供预测 |
| ---: | ---: | ---: | ---: |
| 4 | 49,152 | 0 | 0 |
| 12 | 21,846 | 0 | 0 |
| 32 | 8,192 | 0 | 2,048 |
| 64 | 4,096 | 0 | 1,024 |
| 96 | 2,730 | 0 | 2,047 |
| xorshift32 | 32,776 | 32,873 | 20 |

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

设置环境变量 `LEG_OOO=1` 后重新跑两款 Max9，可用带 ID 的读口检查 CRC。这个模型按 ID 设置 3 至 6 拍读延迟，单拍最多返回一个字。仅适用于 [LSU 测试](../LSU.md) 指定的 RAM 区域。

| 乱序读回归 | 单轮周期 | 总读请求 | 完整转发 | 冲刷后丢弃 | CRC |
| --- | ---: | ---: | ---: | ---: | ---: |
| Max9Performance | 470,335 | 40,260 | 204 | 620 | 5/5 |
| Max9Ultra | 525,759 | 40,296 | 205 | 658 | 5/5 |

读请求、转发和丢弃统计覆盖整个仿真。两核可用 ID 范围不同，读延迟分布也不同。这组数据只检查正确性，不用于比较加速比。CoreMark 未触发部分命中，另用 STRB、STRH 和 LDR 的定向用例检查字节合并。
