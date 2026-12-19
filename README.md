# Common Cells — RTL 设计笔记与常用模块库

本仓库整理了日常数字 IC / FPGA 开发中常用的基础 RTL 模块及自检仿真环境（QuestaSim `sim.tcl`）。下文重点总结 **`reg_slice.sv`** 与 **FWFT FIFO（异步 / 同步）** 的核心实现思路。

---

## 一、`reg_slice.sv`（全带宽 Register Slice / Skid Buffer）实现思路

源文件：[cdc/rtl/reg_slice.sv](cdc/rtl/reg_slice.sv)

### 1. 为什么需要 Register Slice？

在 `valid / ready` 握手机制中，流水线经常遇到两类组合时序瓶颈：
- **前向路径过长**：`in_valid` / `in_data` 经过多层逻辑直连下游。
- **反向路径过长**：下游的 `out_ready` 组合反压回上游多级逻辑（尤其在总线/交叉开关中常见）。

如果只打一拍普通寄存器，虽然切开了前向路径，但 `in_ready = !out_valid || out_ready` 依然把 `out_ready` 组合透传回了上游；若强行对 `ready` 也打一拍，又会导致吞吐率减半（每隔一拍插一个气泡）。

**`reg_slice`（2-entry Skid Buffer）的目标**：同时切断 **前向 (`valid/data`)** 与 **反向 (`ready`)** 两条组合路径，同时保持 **100% 满带宽（每拍 1 笔、0 气泡）**。

### 2. 为什么需要两个槽位（Main + Skid）？

```text
                     +-----------------------+
  in_data ---------->|       out_data        |----------> out_data
               |     |     (out_valid)       |            (out_valid)
               |     +-----------------------+
               |                 ^
               |                 | (skid_valid && out_fire)
               |     +-----------------------+
               +---->|       skid_data       |
                     |     (skid_valid)      |
                     +-----------------------+

  in_ready = rst_n && !skid_valid   <-- 纯寄存器输出，与 out_ready 无组合路径！
```

当 `out_valid == 1` 且下游突然拉低 `out_ready` 反压时：
- 因为 `in_ready` 来自寄存器 `!skid_valid`，这一拍 `in_ready` 仍然为 `1`，上游在这一拍可能已经把一笔新数据送进来了（`in_fire == 1`）。
- 此时主槽 `out_data` 尚未被下游取走，必须由侧滑缓冲槽 **`skid_data`** 接住这笔“刹不住车”的数据，并置位 `skid_valid <= 1`，下一拍 `in_ready` 自然变 `0` 通知上游暂停。

### 3. 三态状态转移一览

记 `in_fire = in_valid && in_ready`，`out_fire = out_valid && out_ready`：

| 当前状态 | 含义 | `in_ready` | 发生事件 | 下一拍动作 |
|---|---|---|---|---|
| **Empty** (`out_valid=0, skid_valid=0`) | 双槽皆空 | `1` | `in_fire` | 写入主槽：`out_data <= in_data`, `out_valid <= 1` |
| **One** (`out_valid=1, skid_valid=0`) | 主槽满、skid 空 | `1` | `in_fire && out_fire` | 边读边写：`out_data <= in_data`, `out_valid <= 1`（零气泡流水） |
| **One** (`out_valid=1, skid_valid=0`) | 主槽满、skid 空 | `1` | `in_fire && !out_fire` | 下游反压：新数据存入 `skid_data`, `skid_valid <= 1` |
| **One** (`out_valid=1, skid_valid=0`) | 主槽满、skid 空 | `1` | `!in_fire && out_fire` | 主槽被取空：`out_valid <= 0` |
| **Full** (`out_valid=1, skid_valid=1`) | 双槽全满 | `0` | `out_fire` | skid 补位到主槽：`out_data <= skid_data`, `skid_valid <= 0` |

### 4. 时序与特性总结
- **前向路径切断**：`out_valid`、`out_data` 均为触发器直接输出。
- **反向路径切断**：`in_ready = rst_n && !skid_valid`，完全不依赖 `out_ready`。
- **满吞吐**：逻辑容量为 2，持续背靠背传输无任何气泡。

---

## 二、FWFT FIFO（First-Word Fall-Through）实现思路

### 1. 什么是 FWFT？为什么不能只靠组合读 RAM？

- **标准 FIFO（Standard Read）**：读端在 T 拍拉高 `rd_en`，T+1 拍才在 `rdata` 上拿到数据（1 拍读延迟）。
- **FWFT FIFO（Show-Ahead / 首字直通）**：只要 FIFO 非空（`!empty` / `rvalid == 1`），队首数据就**已经提前摆在 `rdata` 端口上**；读端在有效读沿采样 `rdata` 的同时拉高 `rd_en` 表示“确认消费”，下一拍 `rdata` 自动切到下一个字。

初学者常用 `assign rdata = mem[raddr];`（组合异步读）来实现 FWFT，但实际工程中有两大缺陷：
1. 无法综合为 FPGA BRAM / ASIC 同步 SRAM（只能消耗大量 LUTRAM 或触发器）。
2. `rdata` 由大位宽组合 MUX 直接驱动，输出时序差且指针切换时存在毛刺。

因此，工程级 FWFT FIFO 的核心思想是：**同步读 RAM（BRAM，1 拍读延迟、输出自带寄存器） + 读端预取/旁路控制**。

---

### 2. 异步 FWFT FIFO 实现思路

源文件：[async_fifo/rtl/fwft/async_fifo_fwft.sv](async_fifo/rtl/fwft/async_fifo_fwft.sv)、[async_fifo/rtl/fwft/fifo_sync_mem.sv](async_fifo/rtl/fwft/fifo_sync_mem.sv)

```text
  wclk 域                      BRAM (Sync-Read)              rclk 域 (FWFT 预取)
  wdata/winc --> [s1_write_ptr] --> [fifo_sync_mem] --rdata--> (直接寄存器输出)
                      |  ^               ^                      ^
                 wgray|  |synced_rgray   | core_rinc            | out_valid -> !rempty
                      v  |               |                      |
                 [gray_sync x2]    [s1_read_ptr] <-- core_rinc = !core_empty && (!out_valid || user_r_fire)
```

**核心逻辑（仅需 1 bit `out_valid` 寄存器）**：
1. **复用同步读 RAM 的输出寄存器作为 FWFT 输出级**：`fifo_sync_mem` 只有在 `read_en == 1` 时才更新 `rdata`，否则保持原值。
2. **自动预取条件**：
   ```systemverilog
   assign user_r_fire = rinc && out_valid;
   assign core_rinc   = !core_empty && (!out_valid || user_r_fire);
   assign rempty      = !out_valid;
   ```
   - **首字落出（Fall-Through）**：FIFO 原本为空（`out_valid == 0`），一旦写域灰码指针同步过来使 `core_empty` 变 `0`，`core_rinc` 自动拉高 1 拍，BRAM 将第一个字读入 `rdata` 并置位 `out_valid <= 1`（`rempty <= 0`）。
   - **零气泡背靠背读**：当 `out_valid == 1` 且下游连续拉高 `rinc` 消费时，只要 `!core_empty`，`core_rinc` 持续为 `1` —— 下游在当前时钟沿取走 `rdata` 的同一拍，BRAM 同步把下一个字打入 `rdata`，实现 **每拍 1 字、0 气泡**。
   - **无读写同地址冲突**：`core_rinc` 只在 `!core_empty` 时有效，且写满回绕时 `wfull` 至少延迟 2 拍 `wclk` 才释放，因此 `write_en` 与 `core_rinc` 永远不会同时读写同一个 RAM 地址。
3. **容量说明**：BRAM 存 `DEPTH = 2**ADDR_WIDTH` 个字，读端预取寄存器额外缓存 1 个字，因此 `rclk` 运行时最大在途容量为 **`DEPTH + 1`**。

---

### 3. 单时钟域 FWFT FIFO 实现思路（BRAM + 1 周期旁路）

源文件：[sync_fifo_fwft/rtl/sync_fifo_fwft.sv](sync_fifo_fwft/rtl/sync_fifo_fwft.sv)

如果单时钟域 FIFO 只用“先写 RAM、再读 RAM”的预取方式，空 FIFO 写入到读出需要 2 个周期。为了兼顾 **BRAM 映射** 与 **1 周期最低延迟**，本模块加入了直接旁路寄存器 `bypass_reg`：

```text
                     +-------------------+
        wdata ------>|  Sync-Read RAM    |-----> ram_rdata ----+
               |     |  (DEPTH entries)  |                     |   +-----+
               |     +-------------------+                     +-->| MUX |--> rdata
               |                                               |   +-----+
               |     +-------------------+                     |      ^
               +---->|    bypass_reg     |---------------------+      |
                     +-------------------+                        use_bypass
```

**四个关键设计巧思**：
1. **1 周期直通旁路 (`bypass_en`)**：
   ```systemverilog
   assign mem_empty = (mem_wptr == mem_rptr);
   assign bypass_en = wr_fire && mem_empty && (!out_valid || rd_fire);
   ```
   - 当 FIFO 为空（`out_valid == 0`）写入，或者 FIFO 恰好只有 1 个字在输出级（`mem_empty && out_valid`）且同时读写（`wr_fire && rd_fire`）时，数据直接打入 `bypass_reg` 并置 `use_bypass <= 1`，**下一拍立即可读（延迟仅 1 拍）**，完全不经过 RAM。
2. **精确容量 `DEPTH`，且天然零读写冲突**：
   - 只要 FIFO 非空（`count >= 1`），输出级（`bypass_reg` 或 `ram_rdata`）就必定存着队首的 1 个字。
   - 因此 RAM 内实际驻留的数据量恒满足 `0 <= mem_count <= DEPTH - 1`（永远不会达到 `DEPTH`）。
   - 由此同时带来三大好处：
     - **精确容量**：总容量严格等于 `DEPTH = 2**ADDR_WIDTH`。
     - **零地址冲突**：`ram_wen` 与 `ram_ren` 同时有效时，`mem_count` 必然在 `[1, DEPTH - 1]` 之间，`mem_wptr != mem_rptr` 恒成立，BRAM 永不发生同地址读写冲突。
     - **指针判空极简**：RAM 永远不会满到回绕追上，所以 `mem_empty` 直接就是 `mem_wptr == mem_rptr`，无需扩展位。
3. **纯寄存器状态标志**：
   - `full = count[ADDR_WIDTH]`、`empty = !out_valid`、`rvalid = out_valid`，全部为纯触发器输出。

---

### 4. 两种 FWFT FIFO 对比

| 对比项 | 异步 FWFT (`async_fifo_fwft`) | 单时钟域 FWFT (`sync_fifo_fwft`) |
|---|---|---|
| 时钟域 | 跨时钟域 (`wclk` / `rclk`) | 单时钟域 (`clk`) |
| 存储结构 | 同步读 BRAM (`fifo_sync_mem`) | 同步读 BRAM + `bypass_reg` |
| 空 FIFO 写到读延迟 | Gray 2 级同步 + 1 拍 RAM 预取 | **1 拍**（旁路直通） |
| 有效容量 | `DEPTH + 1`（`rclk` 停振时 `DEPTH`） | 精确 `DEPTH` |
| 连续读吞吐 | 1 word / cycle（0 气泡） | 1 word / cycle（0 气泡） |
| RAM 同地址冲突 | 无（CDC 指针天然隔离） | 无（RAM 占用恒 `<= DEPTH - 1`） |

---

## 三、QuestaSim 仿真入口

各核心目录均提供独立的 `sim.tcl` 与波形配置，在 QuestaSim Transcript 中切换至对应目录执行 `do sim.tcl` 即可：

- **CDC 模块与 `reg_slice`**：在 `cdc/` 下执行
  ```tcl
  do sim.tcl                         ;# 默认 fast_to_slow + wave.do
  set CASE all; do sim.tcl           ;# 跑完全部 5 组回归
  ```
- **异步 FIFO（含 FWFT / Style #1 / Style #2）**：在 `async_fifo/` 下执行
  ```tcl
  do sim.tcl                         ;# 默认 async_fifo_fwft + wave_fwft.do
  set MODE style1; do sim.tcl        ;# 切换 Style #1
  set MODE style2; do sim.tcl        ;# 切换 Style #2
  ```
- **单时钟域 FWFT FIFO**：在 `sync_fifo_fwft/` 下执行
  ```tcl
  do sim.tcl                         ;# 运行 tb_sync_fifo_fwft + wave.do
  ```
