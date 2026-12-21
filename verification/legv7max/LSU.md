# Max9 乱序访存

| 配置 | ROB | Store Buffer | MSHR | 每拍返回 |
| --- | ---: | ---: | ---: | ---: |
| Max9Performance | 32 | 8 | 4 | 1 字 |
| Max9Ultra | 64 | 16 | 8 | 1 字 |

默认 `OOO_RAM=0`，保留原有队首访存接口。启用时将 `RAM_BASE` 设为 256 KiB 对齐的物理地址，整段必须是无副作用、不会报错的普通 RAM。两个端口必须访问同一份存储。

* `rd_valid && rd_ready` 接受一笔对齐的 32 位读，携带 `rd_addr` 和 `rd_id`。Performance 的请求和响应 ID 为 2 位，Ultra 为 3 位。反压期间地址、ID 和 valid 保持稳定，其余空槽仍可分配。
* 最早下一拍用 `rd_rsp_valid && rd_rsp_ready` 返回 `rd_rsp_id` 和 `rd_rsp_data`，每个请求仅返回一次，顺序不限。复位时两端共同清空请求。
* 分支冲刷后，已分配的 ID 保留到响应被丢弃。外部仍须完成握手。原有 `dbus` 负责按序写和保守路径，单核写必须能在发出时被接收。

新路径处理 A32 无条件、自然对齐、无基址写回的普通读写（含立即数寻址与常量移位寄存器偏移），支持同拍 Store Buffer 入队与较早写向较晚读的字节级转发/MSHR 分配并行。每个字节选取距离当前读最近的较早写。全命中直接旁路，部分命中把字节掩码与数据保存在 MSHR 内，返回后合并再做符号扩展。写只在 ROB 队首对外生效。

较早的未知地址、设备访问、屏障和独占操作阻止后续读越过。MMU、D-cache、SMP 或 Thumb 启用时退回原路径。每个 MSHR 跟踪一笔字读取，未实现整行回填或同址请求合并。

运行 `python verification/legv7max/lsu.py` 检查并发、反压、混合位宽、误预测迟到响应、DMB、DSB、LDREX/STREX 和 MMIO。需要 Vivado XSIM。CI 使用 Verilator。
