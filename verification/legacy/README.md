# 处理器 IP 构建与启动测试

[GitHub Actions](../../.github/workflows/ci.yml) 分别编译十款处理器的公开顶层，使用与 `make lint` 相同的 RTL 清单。每款核独立运行 256 拍，检查指令退休、写地址、写数据、字节使能与写入次数。

| 启动模式 | 处理器 |
|---|---|
| Thumb 向量表 | Embedded0、Embedded0Plus、Embedded3 |
| A32 | RT4、Max0、Max0Plus、Max0Performance、Max9、Max9Performance、Max9Ultra |

所有核先计算 37 + 5，向地址 `0x40` 写入 42。Embedded 系列只写一次。A32 核继续检查屏障、半字乘法、双字访存、扩展旋转和字节独占写。RT4 共写 8 次。带 VFP 的 Max 系列再检查 VMSR、VABS、VPUSH、VPOP、栈内容和 SP，共写 13 次。

Max9Performance 和 Max9Ultra 还会核对 IP 清单、ROB 项数与标签位宽。详见 [Legv7Max 锁步](../legv7max/)。

在仓库根目录运行。默认使用 Vivado XSIM，设置 `LEG_SIM=verilator` 可使用与 CI 相同的 Verilator。

```bash
python verification/legacy/smoke.py radix-max9
python verification/legacy/smoke.py --help
```
