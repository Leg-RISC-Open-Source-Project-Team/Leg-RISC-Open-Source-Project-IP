# Radix-Max9Ultra · Legv7Max

[中](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.md) · [EN](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.en.md) · [JA](./RADIX_MAX9_ULTRA_TECHNICAL_REFERENCE_MANUAL.ja.md) · [RTL](../rtl/radix_max9_ultra_core.sv)

16 项 ROB，整数、分支与乘法／浮点分用 4 个深度为 6 的发射队列。访存按序从 ROB 队首发起。

128 位取指。额外两槽只接收符合条件的无条件 A32 整数指令。Thumb、跨页或启用原指令缓存时走双宽路径。第四整数槽与分支共享发射资源。最多发射 6 条，最多退休 4 条。

TAGE 使用 4、12、36、96 位历史。预取端口每次接收 16 字节，向前查找四行，优先预测目标。仅向无副作用的指令存储器返回 `pf_ready`。

## 仿真结果

- QEMU Cortex-A9 · 3,034/3,034
- 独立整数加法 · 1,024 / 256 = **4.00 IPC**
- [`make lockstep`](../../../verification/legv7max/README.md) · [JSON](../../../verification/legv7max/results.json)
