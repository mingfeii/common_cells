# 高性能 AXI4 引擎库（In-Order Outstanding DMA + Multi-ID Pipelined Slave）

本目录面向 **高带宽 DDR3/DDR4 搬运** 与 **多主机（Multi-Master）AXI Interconnect 场景**，提供支持 **单 ID 顺序未决（In-Order Outstanding）** 的高性能读写 DMA，以及支持 **多 Master ID 完整透传与流水并发** 的 AXI4-Full 从机。

全部缓冲直接复用本仓库的 [sync_fifo_fwft.sv](../sync_fifo_fwft/rtl/sync_fifo_fwft.sv) 与 [axis_fifo.sv](../axi4/rtl/axis_fifo.sv)。

---

## 一、目录结构

```text
axi4_hp/
├── rtl/
│   ├── axi4_hp_dma_mm2s.sv         # 高性能读 DMA（AR/R 解耦 + 端到端 Credit 流控 + Outstanding）
│   ├── axi4_hp_dma_s2mm.sv         # 高性能写 DMA（AW/W/B 三通道流水解耦 + Outstanding）
│   ├── axi4_multi_id_slave.sv      # 多主机 Multi-ID 流水线 AXI4-Full 从机（BRAM + AWID/ARID 精确回传）
│   └── axi4_n_to_1_interconnect.sv # N-to-1 多主机 Multi-ID 聚合互联（自动扩展 ID + AW/W 保序）
├── tb/
│   ├── tb_axi4_hp.sv               # 高性能 DMA + Multi-ID 从机自检 Testbench
│   └── tb_axi4_interconnect.sv     # 2 主机并发经 Interconnect 访问 Multi-ID 从机自检
├── sim.tcl                         # QuestaSim 一键仿真脚本
├── wave.do                         # QuestaSim 分组波形配置
└── README.md                       # 本设计文档
```

---

## 二、高性能设计思路详解

### 1. 高性能读 DMA：`axi4_hp_dma_mm2s.sv`（In-Order Outstanding + Credit 流控）

```text
                +------------------+   {is_last, tail_mask}   +----------------+
  cmd_addr/len->|  AR Issue Engine |------------------------->|  u_meta_fifo   |
                | (4KB拆分+Credit) |                          +-------+--------+
                +--------+---------+                                  |
                         | m_axi_ar (ARID=0, 预发最多 MAX_OUTSTANDING 笔) |
                         v                                            v
                    AXI Interconnect ---> m_axi_r ---> [u_out_fifo (axis_fifo)] ---> m_axis
                         ^                                            |
                         +--------- m_axis_fire (+1 credit) ----------+
```

**核心秘诀：端到端输出 FIFO 信用额度（Credit Flow Control）**
1. 固定 `m_axi_arid = 0`：根据 AXI4 规范，相同 `ARID` 的读返回严格按序，无需重排缓存（Reorder Buffer）。
2. `avail_credits` 复位为 `FIFO_DEPTH`（输出 `axis_fifo` 的总容量）：
   - `AR` 每发出一笔 `N` 拍的 Burst，立即扣除 `N` 个 credit（`avail_credits -= N`）；
   - 下游 `m_axis` 每消费 1 拍数据，归还 1 个 credit（`avail_credits += 1`）；
   - 仅当 `avail_credits >= next_burst_beats` 且 `outstanding_cnt < MAX_OUTSTANDING` 时才允许发下一笔 `AR`。
3. **绝对防死锁 + 零 R 通道反压**：由于每一笔发出去的 `AR` 都在输出 FIFO 里提前占好了车位，`RDATA` 回来时 `u_out_fifo` 永远不会满，`m_axi_rready` 持续保持 `1'b1`，彻底隐藏 DDR 读延迟。

---

### 2. 高性能写 DMA：`axi4_hp_dma_s2mm.sv`（AW / W / B 三通道流水解耦）

```text
                                     +--> [u_w_cmd_fifo] --> W Stream Engine --> m_axi_w
                                     |                         ^
  cmd_addr/len -> [AW Issue Engine] -+                         |
                  (4KB拆分, AWID=0)  |                     [u_in_fifo] <-- s_axis
                                     +--> [u_b_cmd_fifo] --> B Response Engine <-- m_axi_b
```

- **AW 通道提前领跑**：只要 `b_outstanding_cnt < MAX_OUTSTANDING`，`AW` 算完 4 KB 边界拆包后立刻发给 DDR 控制器（提前做 Bank 预充电），同时将每笔元数据分别压入 `u_w_cmd_fifo` 和 `u_b_cmd_fifo`，**完全不等 W 或 B 完成**。
- **W 通道零气泡连续写**：从 `u_w_cmd_fifo`（FWFT）零延迟切换下一笔 Burst，连续从 `u_in_fifo` 抽数据发往 `m_axi_w`。
- **B 通道独立回收**：`m_axi_bready` 持续接收写响应并递减 `b_outstanding_cnt`，直到最后一笔 `BVALID` 到达才发出 `done_pulse`。

---

### 3. 多主机 Multi-ID 从机：`axi4_multi_id_slave.sv`

在多主机系统中（如 CPU + VDMA + 自定义 DMA 同时经由 AXI Interconnect 访问同一个自定义 Slave），Interconnect 会在 `AWID` / `ARID` 高位拼入主机编号，用来把返回响应路由回对应的主机。如果 Slave 忽略 ID 或直接写死 `BID=0/RID=0`，系统立刻死锁或错路由。

本模块的设计思路：
- **写通道（`AWID -> BID` 精确回传）**：
  - `u_aw_fifo`（深度 `MAX_OUTSTANDING`）提前接收来自不同主机的多笔 `{awid, addr, burst}`；
  - `W` 通道按序将数据写入带 `WSTRB` 的同步 BRAM，并在 `WLAST` 时把当前笔对应的 `aw_cur_id` 压入 `u_b_fifo`；
  - `B` 通道直接从 `u_b_fifo` 输出 `s_axi_bid`，保证每笔写响应精准回到对应主机。
- **读通道（`ARID -> RID` 精确逐拍标注 + 零气泡 BRAM 流水）**：
  - `u_ar_fifo` 接收来自不同主机的多笔 `{arid, addr, len, burst}`；
  - 读地址生成器每拍发起 1 次同步 BRAM 读，并将 `{pipe_id, pipe_last}` 与 1 拍后的 `ram_rdata` 打包送入 8 深的 `u_r_fifo`（`sync_fifo_fwft`，保留 `r_fifo_count <= 5` 余量吸收流水线）；
  - 即使连续两笔 `AR` 来自**完全不同的 `ARID`**，输出端 `R` 通道依然保持每拍 1 字、零气泡，且**每一拍 `RDATA` 都精确标注对应的 `s_axi_rid`**。

---

### 4. N-to-1 多主机 Multi-ID 聚合互联：`axi4_n_to_1_interconnect.sv`

```text
  Master 0 (S_ID_W) --+                                        +--> m_axi_aw/ar (ID = {master_idx, s_id})
                      +--> [Round-Robin Arb + u_w_owner_fifo] -+
  Master 1 (S_ID_W) --+                                        +<-- m_axi_b/r   (按 ID 高位精准路由回原 Master)
```

- **ID 高位自动扩展**：输出端 `M_ID_WIDTH = S_ID_WIDTH + log2(NUM_MASTERS)`，在 `AW`/`AR` 获胜时将主机编号拼入 `AWID`/`ARID` 高位；下游从机返回 `B`/`R` 时，互联直接解码 `BID`/`RID` 高位路由回对应主机并剥离高位还原原始 `S_ID_WIDTH`。
- **`u_w_owner_fifo` 保证 AXI4 写数据严格保序**：AXI4 规范允许 `AW` 提前于 `W` 发出，但多主机聚合后的 `W` 突发必须严格按照 `AW` 获胜顺序送入从机。每当 `AW` 握手成功，互联将获胜主机编号压入 `u_w_owner_fifo`（`sync_fifo_fwft`），`W` 通道按队首编号直通对应主机的 `WDATA` 直到 `WLAST` 才弹出，既支持 `AW` 提前排队又绝不串数据。

---

## 三、QuestaSim 仿真运行

在 QuestaSim Transcript 中切换到 `axi4_hp/` 目录后执行：

```tcl
do sim.tcl
```

[tb_axi4_hp.sv](tb/tb_axi4_hp.sv) 自动验证以下 2 大核心场景并打印 `PASS tb_axi4_hp: ALL TEST CASES PASSED`：
1. **CASE 1（高性能 Outstanding DMA 闭环）**：`axi4_hp_dma_s2mm` -> `axi4_multi_id_slave` -> `axi4_hp_dma_mm2s` 跨 4 KB 边界传输 **250 字节**（`0x0FC0`，63 拍，尾拍 2 字节非对齐），实测峰值 **`peak_wr_out = 4, peak_rd_out = 4`**，数据与 `TKEEP`/`TLAST` 完全一致。
2. **CASE 2（多主机 Multi-ID 并发流水）**：连续向 `axi4_multi_id_slave` 压入 4 笔不同 `AWID`（`1, 5, A, F`）校验 `BID` 精确回传；再连续压入 4 笔不同 `ARID`（`2, 7, 9, E`）叠加随机 `RREADY` 背压，逐拍校验 `RID`、`RDATA`、`RLAST` 全部精准匹配。
