# Leg Radix-Max9Performance · Legv7Max

[中](./docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](rtl/radix_max9_performance_core.sv)

![Leg Radix-Max9 Series Microarchitecture](../../assets/max9_architecture.png)

32 项 ROB，整数、分支与乘法／浮点分用 4 个深度为 12 的发射队列。默认队首访存，可启用 [8 项写缓冲与 4 项 MSHR](../../verification/legv7max/LSU.md)。

双宽解码和退休。独立分支端口让整数运算与分支并行。

TAGE 使用 4、12、36、96、192 位历史。预取端口每次接收 16 字节，向前查找四行，优先预测目标。仅向无副作用的指令存储器返回 `pf_ready`。

[XSIM + QEMU](../../verification/legv7max/) · 54,287/54,287 · 2.00 IPC

## 独立构建

在仓库根目录执行 `python verification/legacy/smoke.py radix-max9-performance`。默认使用 XSIM，CI 使用 Verilator。检查复位启动、32 项 ROB、寄存器依赖和一次完整的 32 位存储。源文件顺序见 [IP 清单](radix_max9_performance.core)。

[构建与启动测试](../../.github/workflows/ci.yml) · [51 组锁步与异常验证](../../.github/workflows/legv7max.yml)
