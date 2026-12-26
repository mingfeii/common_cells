# 工业级 AXI4 组件库（AXI4-Lite / AXI4-Stream / AXI4 DMA）

本目录提供一套符合 **ARM AMBA AXI4 / AXI4-Lite / AXI4-Stream（IHI 0022E / IHI 0051A）** 规范的工业级 FPGA RTL 基础组件，统一采用 `valid / ready` 流式握手，并直接复用本仓库的 [sync_fifo_fwft.sv](../sync_fifo_fwft/rtl/sync_fifo_fwft.sv) 作为缓冲核心。

---

## 一、目录结构

```text
axi4/
├── rtl/
│   ├── axi4_lite_slave.sv       # AXI4-Lite 从机寄存器桥（AW/W 完全解耦 + WSTRB）
│   ├── axis_fifo.sv             # AXI4-Stream 同步 FIFO（封装 sync_fifo_fwft）
│   ├── axis_async_fifo.sv       # AXI4-Stream 跨时钟域异步 FIFO（封装 async_fifo_fwft）
│   ├── axis_arb_mux.sv          # AXI4-Stream N-to-1 锁包轮询合路器（TLAST 保护）
│   ├── axis_demux.sv            # AXI4-Stream 1-to-N 分发器（按 tdest 路由）
│   ├── axis_width_converter.sv  # 整数倍 AXI4-Stream 位宽转换器（Upsizer/Downsizer）
│   ├── axis_gearbox.sv          # 任意字节整数倍（非整数比）无气泡流式位宽转换器（如 64b<->24b）
│   ├── axi4_dma_mm2s.sv         # AXI4 Memory-Mapped 读 -> AXI4-Stream DMA 引擎（自动 4KB 拆包）
│   └── axi4_dma_s2mm.sv         # AXI4-Stream -> AXI4 Memory-Mapped 写 DMA 引擎（自动 4KB 拆包）
├── tb/
│   ├── tb_axi4_suite.sv         # Lite + AXIS + DMA 综合自检 Testbench
│   ├── tb_axis_gearbox.sv       # Gearbox 8B<->3B 零气泡与串级环回自检 Testbench
│   └── tb_axis_interconnect.sv  # 2路合路 -> 异步跨时钟 FIFO -> 2路分发闭环自检
├── sim.tcl                      # QuestaSim 一键仿真脚本（支持 suite / gearbox / all）
├── wave.do                      # 综合套件波形配置
├── wave_gearbox.do              # Gearbox 波形配置
└── README.md                    # 本设计文档
```

---

## 二、核心模块设计思路

### 1. AXI4-Lite Slave (`axi4_lite_slave.sv`)

工业级 AXI4-Lite 从机最容易踩的坑是**假设 `AW` 与 `W` 通道一定在同一拍到达**。实际在 Xilinx/Intel Interconnect 或处理器总线中，`AW` 先到、`W` 先到、两者同拍到达三种情况都会发生。

本模块的设计思路：
- **AW / W 完全解耦**：分别用 `aw_seen` 与 `w_seen` 锁存先到达的通道；只要两者集齐（无论同拍还是隔拍），立即产生 1 拍 `reg_wr_en` 提交写操作并拉高 `s_axil_bvalid`。
- **死锁防护与时序安全**：
  - `s_axil_bvalid`、`s_axil_rvalid`、`s_axil_rdata` 全为触发器直接输出，彻底杜绝与主机之间的组合环路。
  - 写响应未握手前（`s_axil_bvalid && !s_axil_bready`），自动拉低 `awready` / `wready` 防止覆盖未完成的写事务。
- **字节使能 (`WSTRB`)**：完整透传 `reg_wr_strb`，支持非整字（8-bit / 16-bit）寄存器局部写。

---

### 2. AXI4-Stream 组件 (`axis_fifo.sv` & `axis_width_converter.sv`)

#### `axis_fifo.sv`
将 `{TLAST, TKEEP, TDATA}` 打包送入 [sync_fifo_fwft.sv](../sync_fifo_fwft/rtl/sync_fifo_fwft.sv)：
- 天然具备 **1 拍旁路延迟**、**BRAM 友好同步读**、**零气泡满带宽**、**无同地址读写冲突** 四大优势。

#### `axis_width_converter.sv`
编译期根据 `S_DATA_WIDTH` 与 `M_DATA_WIDTH` 自动例化三种模式：
- **Upsizer（窄 -> 宽，如 8b -> 32b）**：
  - 按 LSB-first 顺序拼装 `RATIO = M_DATA_WIDTH / S_DATA_WIDTH` 拍窄数据。
  - **早到 `TLAST` 处理**：若一包数据长度不是 `RATIO` 的整数倍，遇到 `s_axis_tlast == 1` 时立即将高位未填满的 `m_axis_tkeep` 清零并推出宽字，同时传递 `m_axis_tlast = 1`。
- **Downsizer（宽 -> 窄，如 32b -> 8b）**：
  - 按 LSB-first 逐拍拆出窄数据。
  - **自动跳过尾部空字节**：实时检测更高 lane 是否还有非零 `tkeep`（`has_more_lanes`），一旦后面全是空字节，立即将当前 lane 判定为 `is_last_lane` 并输出 `m_axis_tlast = buf_last`，不会多吐无效零字节。

#### `axis_gearbox.sv`（统一架构：任意字节整数倍无气泡 Gearbox，如 `64b <-> 24b`）

只需要 **1 个统一模块**，通过参数 `S_DATA_WIDTH = 8 * IN_BYTES` 和 `M_DATA_WIDTH = 8 * OUT_BYTES` 即可覆盖所有非整数比转换（`64b->24b`、`24b->64b`、`40b<->64b`、`24b<->32b` 等）：

1. **为什么缓冲深度必须取 `BUF_BYTES = IN_BYTES + OUT_BYTES + min(IN_BYTES, OUT_BYTES) - 1`？**
   - 以 `8B -> 3B` 为例，若只给 `8 + 3 = 11` 字节，当缓存剩余 `cnt = 5` 时，`11 - 5 = 6 < 8` 会阻断输入，下一拍吐出 3 字节后仅剩 2 字节（`< 3`），就会出现 **1 拍输出气泡**。
   - 取 `BUF_BYTES = 8 + 3 + 3 - 1 = 13` 字节后，每当 `cnt <= 2 * OUT - 1 = 5` 时，剩余空位 `13 - 5 = 8 >= IN`，模块会**自动在吐出 3 字节的同一拍收进下一笔 8 字节**，且 **`s_axis_tready` 完全不依赖 `m_axis_tready`**（零组合反压环路、高主频易收敛），实现 **100% 零气泡**。
   - 对偶地，`3B -> 8B` 时 `BUF_BYTES` 同样为 `13` 字节，在 `cnt = 10` 时空位仍有 `13 - 10 = 3 >= IN`，输入端 `s_axis_tready` 恒为 `1`（100% 零输入气泡）。
2. **数据通路**：低位优先（LSB-first）移位拼接——输出永远直接取 `buf_mem[OUT_BYTES*8 - 1 : 0]`（纯寄存器输出）；当 `m_fire` 时先整体右移 `OUT_BYTES` 字节，当 `s_fire` 时从 `insert_pos = cnt - pop_bytes` 处写入新字节；支持 `TKEEP` 与 `TLAST` 尾包自动冲刷。

#### `axis_async_fifo.sv` / `axis_arb_mux.sv` / `axis_demux.sv`（流式互联三件套）
- **`axis_async_fifo.sv`**：直接封装 [async_fifo_fwft.sv](../async_fifo/rtl/fwft/async_fifo_fwft.sv)，将 `{TLAST, TKEEP, TDATA}` 打包跨时钟域传输（BRAM 友好、零气泡 FWFT），并在写时钟域引出 `s_almost_full` 与 `s_used_words`，适用于“传感器像素时钟域 <-> DDR/系统时钟域”桥接。
- **`axis_arb_mux.sv`（N-to-1 锁包轮询合路）**：采用 Round-Robin 指针 `rr_ptr` 保证多路公平调度；一旦某路获胜，立即置位 `locked <= 1` 锁死通道直到该包最后一个有效节拍（`m_axis_tvalid && m_axis_tready && m_axis_tlast`）完成才释放并推进 `rr_ptr`，彻底避免多路数据包交错打乱；同时输出 `m_axis_tid` 标识来源通道。
- **`axis_demux.sv`（1-to-N 分发）**：根据 `s_axis_tdest` 将输入流零延迟路由至对应输出端口，并仅回传目标端口的 `m_axis_tready`。

---

### 3. AXI4 DMA 引擎 (`axi4_dma_mm2s.sv` & `axi4_dma_s2mm.sv`)

```text
  Descriptor (cmd_addr, cmd_bytes)                 Descriptor (cmd_addr, cmd_bytes)
                 |                                                |
                 v                                                v
  DDR / AXI4 ==> [axi4_dma_mm2s] --> axis_fifo --> m_axis    s_axis --> axis_fifo --> [axi4_dma_s2mm] ==> DDR / AXI4
                  (AR / R)                                                              (AW / W / B)
```

两个 DMA 引擎共同解决 FPGA 工程中最关键的三个硬件细节：

1. **严格遵守 ARM AXI4 4 KB 边界规则（§A3.4.1）**：
   - AXI4 规范严禁单次 Burst 跨越 4 KB (`0x1000`) 地址边界。
   - 每次进入 `ST_CALC` 时，硬件实时计算距离下一个 4 KB 边界的剩余拍数：
     ```systemverilog
     bytes_to_4kb = 13'd4096 - {1'b0, cur_addr[11:0]};
     beats_to_4kb = bytes_to_4kb >> ADDR_LSB;
     next_burst_beats = min(rem_beats, beats_to_4kb, MAX_BURST_LEN);
     ```
   - 无论描述符起始地址多接近 4 KB 边界、传输长度多长，都能自动拆分成合规的 `INCR` Burst。
2. **支持任意字节长度（非字对齐尾包）**：
   - `cmd_bytes` 不必是 `DATA_WIDTH/8` 的整数倍。
   - 最后一次 Burst 的最后一拍自动计算 `tail_mask`：
     - **MM2S**：在最后一拍输出精确的 `m_axis_tkeep = tail_mask` 与 `m_axis_tlast = 1`。
     - **S2MM**：将 `m_axi_wstrb = fifo_m_tkeep & last_strb_mask`，保证绝不误写超出 `cmd_bytes` 的邻近内存字节。
3. **总线与流解耦**：
   - 内部各集成一颗 `axis_fifo`（底层为 `sync_fifo_fwft`），有效吸收上游/下游流背压与 DDR/AXI 仲裁延迟。

---

## 三、QuestaSim 仿真运行

在 QuestaSim Transcript 中切换到 `axi4/` 目录后执行：

```tcl
do sim.tcl                   ;# 默认运行 tb_axi4_suite (Lite + AXIS + DMA)
set MODE gearbox; do sim.tcl ;# 运行 tb_axis_gearbox (8B<->3B 零气泡 Gearbox)
set MODE all;     do sim.tcl ;# 依次跑完两套 Testbench
```

[tb_axi4_suite.sv](tb/tb_axi4_suite.sv) 自动运行以下 3 大测试套件并打印 `PASS tb_axi4_suite: ALL 3 TEST SUITES PASSED`：
1. **AXI4-Lite Slave**：验证同拍 AW+W、AW 先于 W、W 先于 AW、局部 `WSTRB = 4'b1010` 写、以及 `BREADY`/`RREADY` 延迟反压。
2. **AXI4-Stream 位宽转换链**：`8b -> 32b Upsizer -> axis_fifo -> 32b -> 8b Downsizer`，发送非 4 字节对齐的 13 字节包（含随机反压），逐字节比对数据与 `TLAST`。
3. **AXI4 DMA S2MM + MM2S 跨 4 KB 边界闭环**：从 `0x0FE0` 发起 **103 字节**（跨 `0x1000` 边界 + 超 `MAX_BURST_LEN=16` + 3 字节非对齐尾包）的 S2MM 写 + MM2S 读闭环；从机 RAM 模型内置 4 KB 边界违例断言、随机 `READY`/`VALID` 反压及越界写哨兵字节检查，自动拆分为 3 次合规 Burst（8 beats + 16 beats + 2 beats）并全部通过。
