# Leg Radix-Max9Ultra · Legv7Max

[中](./docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./docs/RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](rtl/radix_max9_ultra_core.sv)

![Leg Radix-Max9 Series Microarchitecture](../../assets/max9_architecture.png)

64 项 ROB，整数、分支与乘法／浮点分用 4 个深度为 16 的发射队列。默认队首访存，可启用 [16 项写缓冲与 8 项 MSHR](../../verification/legv7max/LSU.md)。

128 位取指。额外两槽只接收符合条件的无条件 A32 整数指令。Thumb、跨页或启用原指令缓存时走双宽路径。第四整数槽与分支共享发射资源。最多发射 6 条，最多退休 4 条。

TAGE 使用 4、12、36、96、192 位历史。预取端口每次接收 16 字节，向前查找四行，优先预测目标。仅向无副作用的指令存储器返回 `pf_ready`。

[XSIM + QEMU](../../verification/legv7max/) · 54,287/54,287 · 4.00 IPC

## 独立构建

在仓库根目录执行 `python verification/legacy/smoke.py radix-max9-ultra`。默认使用 XSIM，CI 使用 Verilator。检查复位启动、64 项 ROB、寄存器依赖和一次完整的 32 位存储。源文件顺序见 [IP 清单](radix_max9_ultra.core)。

[构建与启动测试](../../.github/workflows/ci.yml) · [51 组锁步与异常验证](../../.github/workflows/legv7max.yml)
