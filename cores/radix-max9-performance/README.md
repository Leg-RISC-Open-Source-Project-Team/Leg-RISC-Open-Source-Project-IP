# Leg Radix-Max9Performance · Legv7Max

[中](./docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./docs/RADIX_MAX9_PERFORMANCE_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](rtl/radix_max9_performance_core.sv)

32 项 ROB，整数、分支与乘法／浮点分用 4 个深度为 6 的发射队列。访存按序从 ROB 队首发起。

双宽解码和退休。独立分支端口让整数运算与分支并行。

TAGE 使用 4、12、36、96 位历史。预取端口每次接收 16 字节，向前查找四行，优先预测目标。仅向无副作用的指令存储器返回 `pf_ready`。

[XSIM + QEMU](../../verification/legv7max/) · 4,186/4,186 · 2.00 IPC
