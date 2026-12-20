# LegSLC 技术参考手册（Technical Reference Manual）

> **版本**：`Leg2026-24` · **VLNV**：`leg:interconnect:leg_slc:1.0.0` · **许可证**：`Apache-2.0`  
> **语言**：**简体中文** · [English](./LEG_SLC_TECHNICAL_REFERENCE_MANUAL.en.md) · [日本語](./LEG_SLC_TECHNICAL_REFERENCE_MANUAL.ja.md)

---

## 1. 概述

`LegSLC`（`cores/leg-slc/rtl/leg_slc.sv`）是 Leg RISC 开源项目独立发布的**原生净室参数化系统级共享末级缓存（System-Level Cache / Shared L3 SLC）互联 IP**。它位于多核处理器集群（如 `Radix-Max9Performance` / `Radix-Max9Ultra` / `LegSCU` 下游或 DMA/异构主设备）与片外 DDR/主存控制器之间，提供统一的多主轮转仲裁、写回写分配缓存、非缓存地址段旁路以及单周期对端侦听失效广播。

当 `Radix-Max9Performance` 或 `Radix-Max9Ultra` 将其内置参数 `L3_KB` 设为 `0` 时，核内私有 L3 自动旁路，可直接把多核下游端口接入共享 `LegSLC`。

---

## 2. 顶层参数（Parameters）

| 参数名 | 类型 | 默认值 | 说明 |
| :--- | :--- | ---: | :--- |
| `NUM_MASTERS` | `int` | `4` | 上游主端口数量（支持 `1..8`），采用轮转公平仲裁 |
| `SLC_KB` | `int` | `256` | SLC 总容量（单位 KiB，可按需配置 `16` / `64` / `256` / `1024` 等） |
| `WAYS` | `int` | `4` | 组相联路数（优先分配无效路，满时按组轮转替换） |
| `LINE_BYTES` | `int` | `32` | 缓存行大小（字节，须为 4 的 2 次幂倍数，如 `16` / `32` / `64`） |
| `CACHEABLE_HI4` | `logic [3:0]` | `4'h4` | 可缓存物理地址高 4 位匹配前缀（其余地址段自动直通旁路） |

---

## 3. 端口接口说明

| 信号组 | 信号名 | 方向 | 位宽 | 说明 |
| :--- | :--- | :---: | :--- | :--- |
| 时钟复位 | `clk`, `rst_n` | In | `1` | 上升沿时钟、低有效异步复位 |
| 上游主端口 | `m_req`, `m_we` | In | `[NUM_MASTERS-1:0]` | 各主设备请求与写使能 |
| 上游主端口 | `m_be` | In | `[NUM_MASTERS-1:0][3:0]` | 字节写使能（支持部分字节合并写入） |
| 上游主端口 | `m_addr`, `m_wdata` | In | `[NUM_MASTERS-1:0][31:0]` | 物理地址与 32 位写数据 |
| 上游主端口 | `m_ready`, `m_rvalid` | Out | `[NUM_MASTERS-1:0]` | 请求握手接受信号与完成/读返回有效脉冲 |
| 上游主端口 | `m_rdata` | Out | `[NUM_MASTERS-1:0][31:0]` | 读返回数据 |
| 侦听广播 | `snoop_valid` | Out | `[NUM_MASTERS-1:0]` | 一致性写入完成拍向其余主设备发出 1 周期失效广播 |
| 侦听广播 | `snoop_paddr` | Out | `[31:2]` | 侦听失效物理字地址 |
| 下游主存口 | `mem_req`, `mem_we`, `mem_be` | Out | `1` / `1` / `4` | 面向 DDR/后端 RAM 的 32 位突发读写请求 |
| 下游主存口 | `mem_addr`, `mem_wdata` | Out | `32` | 后端物理地址与写回/写穿数据 |
| 下游主存口 | `mem_ready`, `mem_rvalid`, `mem_rdata` | In | `1` / `1` / `32` | 支持后端任意反压（`mem_ready=0`）与非零等待读返回 |
| MMIO 控制 | `reg_we`, `reg_addr`, `reg_wdata`, `reg_rdata` | In/Out | `1` / `8` / `32` / `32` | 控制与遥测寄存器访问窗口 |
| 遥测状态 | `perf_hits`, `perf_misses`, `perf_evictions`, `perf_snoops`, `maint_busy` | Out | `32` × 4 / `1` | 硬件性能计数器与维护忙状态 |

---

## 4. 微架构与状态机

- **仲裁与命中路径**：空闲态 `S_IDLE` 采用轮转指针 `rr_ptr` 选中请求主设备；命中且非强制写穿时单周期完成读写返回，并在一致性写命中时向对端主设备广播 `snoop_valid`。
- **缺失与替换流程**：
  1. 优先挑选当前组内的无效路；若全部有效，则按组替换指针 `repl_ptr[set]` 选择牺牲路；
  2. 若牺牲路为脏行，先进入 `S_WB_REQ` 逐字写回整条缓存行并累加 `perf_evictions`；
  3. 进入 `S_FILL_REQ` / `S_FILL_WAIT` 从下游主存逐字填充整条缓存行，写缺失在填充同时按 `m_be` 合并写入数据并置脏；
  4. 写完成时单拍向除发起者外的所有主端口广播 `snoop_valid` / `snoop_paddr`。
- **非缓存旁路与强制写穿**：当 `slc_enable=0` 或 `m_addr[31:28] != CACHEABLE_HI4` 时走 `S_BYPASS` 直通下游；当 `force_wt=1` 时写操作经 `S_WT_WRITE` 同步直写下游。
- **O(1) 复位设计**：`way_valid` 与 `way_dirty` 采用按路打包位向量，复位仅需 1 拍清零控制与状态向量，不复位 `tag_mem` / `data_mem`，便于 FPGA BRAM 与 ASIC SRAM 映射。

---

## 5. MMIO 控制与遥测寄存器表

| 偏移 | 寄存器名 | 权限 | 复位值 | 位域定义 |
| :--- | :--- | :---: | :--- | :--- |
| `+0x00` | `SLC_CTRL` | R/W | `0x0000_0001` | `bit[0]`：SLC 使能（默认 1）；`bit[1]`：强制写穿模式（Force Write-Through） |
| `+0x04` | `SLC_CONFIG` | RO | 参数编码 | `{SLC_KB[15:0], WAYS[7:0], LINE_BYTES[7:0]}` |
| `+0x08` | `SLC_MAINT` | WO | `0x0000_0000` | 写 `bit[0]=1`：单拍全失效（Invalidate All）；写 `bit[1]=1`：全清刷并失效（Clean + Invalidate All，期间 `maint_busy=1`） |
| `+0x10` | `SLC_HITS` | RO | `0x0000_0000` | 缓存命中次数 |
| `+0x14` | `SLC_MISSES` | RO | `0x0000_0000` | 缓存缺失次数 |
| `+0x18` | `SLC_EVICTIONS` | RO | `0x0000_0000` | 脏行替换/清刷写回次数 |
| `+0x1C` | `SLC_SNOOPS` | RO | `0x0000_0000` | 对端侦听失效广播次数 |

---

## 6. 独立验证摘要

测试台 `tb/tb_leg_slc.sv` 在 `NUM_MASTERS=4, SLC_KB=16, WAYS=4, LINE_BYTES=32` 及后端周期性反压（`mem_ready` 每 5 拍停顿 1 拍）下覆盖 7 项测试：
1. `SLC_CONFIG` 参数回读校验；
2. 冷启动读缺失填充与跨主设备共享命中；
3. 部分字节使能（`4'b0110`）写命中与对端侦听广播计数验证；
4. 5 路同组冲突触发 4 路脏行写回替换并核对后端 DRAM；
5. 非缓存 MMIO 地址段直通读写旁路；
6. 200 次多主随机读写/部分字节写/冲突替换压测；
7. `SLC_MAINT=0x2` 全清刷后对全部 64 KiB 后端 DRAM 做逐字比对。

实测结果（XSIM 与 Verilator `-Werror-WIDTH -Werror-LATCH` 均通过）：`LEG_SLC PASS hits=106 misses=103 evictions=79 snoops=117`。
