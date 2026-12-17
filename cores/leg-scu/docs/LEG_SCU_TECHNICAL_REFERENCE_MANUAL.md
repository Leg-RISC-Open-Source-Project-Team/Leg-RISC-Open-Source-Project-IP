# LegSCU 原生净室多核侦听控制单元（Snoop Control Unit）技术参考手册

> **工作组**：`Leg RISC Open Source Project` · **版本**：`Leg2026-11` · **顶层模块**：`leg_scu`（`rtl/leg_scu.sv`）

## 1. 架构特性
- 参数化支持 **`NUM_CORES = 1..8`** 对称或异构 SMP 处理器集群；
- **单周期硬件 L1 D-Cache 写侦听失效广播**：避免软件显式 Clean/Invalidate，已在 **4 核 `Radix-Max0` `LegSMP-OS`（`4,540` 次硬件侦听失效 / `473` 次跨核线程迁移零陈旧读）** 与 **双核 `Radix-Max0Performance`（A7 级部分双发 SMP）** 上 100% 实测通过；
- **全局 `LDREX`/`STREX`/`CLREX` 独占监视器**：同拍多核争用严格仅放行 1 核，自动作废其余核心及普通写命中的预约。

## 2. 寄存器映射（`PERIPHBASE + 0x0000`）

| 偏移 | 名称 | 属性 | 说明 |
| :--- | :--- | :---: | :--- |
| `+0x00` | `SCU_CTRL` | R/W | `bit[0]`：使能硬件 L1 D-Cache 写侦听一致性广播 |
| `+0x04` | `SCU_CONFIG` | RO | `{smp_en_mask[7:4], 2'b00, num_cores_m1[1:0]}`（4 核全 SMP 时读回 `0xF3`，2 核读回 `0x31`） |
| `+0x08` | `SCU_CPU_PWR` | R/W | 从核复位释放掩码（复位默认 `0x1`，写 `0x3`/`0xF` 释放从核启动） |
| `+0x0C` | `SCU_INV_ALL` | WO | 写 `1` 发出单拍全集群 L1 D-Cache 失效脉冲（自动清零） |
| `+0x10` | `SCU_SNOOP_BCASTS` | RO | 累计硬件写侦听广播次数 |
| `+0x14` | `SCU_EXCL_COMMITS` | RO | 全局 `STREX` 成功提交次数 |
| `+0x18` | `SCU_EXCL_COLLISIONS` | RO | 全局 `STREX` 跨核冲突拦截次数 |
