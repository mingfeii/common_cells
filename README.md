# Common Cells — FPGA / 数字 IC 常用 RTL 模块库

本仓库整理了实际 FPGA / 数字 IC 开发中高频复用的基础 RTL 模块、自检测试平台（QuestaSim `sim.tcl`）以及时序约束模板，力求开箱即用、代码可读、综合友好（支持 Vivado / Quartus BRAM 推理）。

---

## 模块总览索引

### 1. CDC、复位与流水线

| 目录 | 核心模块 | 功能说明 | 仿真入口 |
|---|---|---|---|
| [cdc/](cdc/) | `cdc_sync_bits` / `cdc_reset_sync` / `cdc_pulse_handshake` / `cdc_mcp_handshake` / `cdc_gray_counter` / `cdc_fifo_1deep` / `cdc_async_fifo` / `reg_slice` | 完整跨时钟域同步套件 + 全带宽 2-entry Skid Buffer（`reg_slice`） | `cd cdc; do sim.tcl` |
| [ready_skib/](ready_skib/) | `ready_skid` / `pipeline` | Ready 通道 Skid Buffer 与流水打拍参考 | `cd ready_skib; do sim.tcl` |
| [pipe_delay/](pipe_delay/) | `pipeline_data_delay` | 参数化多级数据延迟线 | — |

### 2. FIFO

| 目录 | 核心模块 | 功能说明 | 仿真入口 |
|---|---|---|---|
| [async_fifo/](async_fifo/) | `async_fifo_fwft` / `async_fifo_style1` / `async_fifo_style2` | BRAM 友好异步 FWFT FIFO + Cummings Style #1 / #2 异步 FIFO（含详细教程与仿真报告） | `cd async_fifo; do sim.tcl` |
| [sync_fifo_fwft/](sync_fifo_fwft/) | `sync_fifo_fwft` | 单时钟域 BRAM FWFT FIFO（1 拍旁路直通、精确 `DEPTH`、零同地址冲突） | `cd sync_fifo_fwft; do sim.tcl` |
| [fifo_old/](fifo_old/) | `sc_fifo` / `dc_fifo` / `async_fifo` | 历史基础同步/异步 FIFO 归档 | `cd fifo_old/sfifo; do sim.tcl` |

### 3. 仲裁器

| 目录 | 核心模块 | 功能说明 | 仿真入口 |
|---|---|---|---|
| [arbiter/](arbiter/) | `fixed_arbiter` / `rr_arbiter` / `wrr_arbiter` / `matrix_arbiter` | 固定优先级、轮询（RR）、加权轮询（WRR）、矩阵仲裁器 | `cd arbiter; do sim.tcl` |

### 4. AXI4 / AXI-Stream / Avalon 总线与 DMA

| 目录 | 核心模块 | 功能说明 | 仿真入口 |
|---|---|---|---|
| [axi4/](axi4/) | `axi4_dma_mm2s` / `axi4_dma_s2mm` / `axi4_lite_slave` / `axis_fifo` / `axis_async_fifo` / `axis_arb_mux` / `axis_demux` / `axis_width_converter` / `axis_gearbox` | AXI4 DMA、AXI4-Lite 从机、AXI-Stream 全套流控与位宽/变速箱转换 | `cd axi4; do sim.tcl` |
| [axi4_hp/](axi4_hp/) | `axi4_hp_dma_mm2s` / `axi4_hp_dma_s2mm` / `axi4_multi_id_slave` / `axi4_n_to_1_interconnect` | 高性能多 ID AXI4 DMA 与 N-to-1 互联 | `cd axi4_hp; do sim.tcl` |
| [axi4_utils/](axi4_utils/) | `axi4_reg_slice` / `axi4_lite_reg_slice` / `axi4_burst_splitter` / `axi4_lite_interconnect` / `axi4_to_axi4_lite` / `axi4_async_bridge` | **AXI 总线拼图**：5 通道打拍器、4KB 边界 & 最大 Burst 拆分器、1-to-N AXI-Lite 译码互联（含 DECERR）、AXI4→AXI-Lite 协议桥、5 通道异步时钟桥 | `cd axi4_utils; do sim.tcl` |
| [AXI/](AXI/) | `axi_full_to_half_duplex` / `axi_master` / `axi_uart` / `ddr3_wrapper` / `memory_tester` | DDR3 读写测试器、AXI-UART 读桥与板级工程组件 | 见各子目录 `sim.tcl` |
| [avalon/](avalon/) | `dma_read` / `dma_write` / `new_signle_dma_burst_dynamic` | Intel Avalon-MM 动态 Burst DMA 读写组件 | 见各子目录 `sim.tcl` |

### 5. 存储、Cache 与检错纠错

| 目录 | 核心模块 | 功能说明 | 仿真入口 |
|---|---|---|---|
| [Cache/](Cache/) | `dm_cache` / `set_assoc_cache` | 直接映射 Cache 与组相联 Cache | `cd Cache; do sim.tcl` |
| [ecc/](ecc/) | `ecc_secded_enc` / `ecc_secded_dec` / `ecc_secded_ram` | 参数化 **SECDED 扩展汉明码**（纠 1 检 2，支持任意位宽 8/16/32/64/128 bit）+ ECC-BRAM 封装与错误计数 | `cd ecc; do sim.tcl` |
| [crc/](crc/) | `crc_parallel` | 参数化并行 CRC 引擎（支持 CRC-32 / CRC-16 等，零气泡背靠背包） | `cd crc; do sim.tcl` |

### 6. 外设与板级 IO

| 目录 | 核心模块 | 功能说明 | 仿真入口 |
|---|---|---|---|
| [uart/](uart/) | `uart_tx` / `uart_rx` / `uart_top` | 通用串口收发器 | `cd uart; do sim.tcl` |
| [spi_master/](spi_master/) | `spi_master_core` / `spi_master_top` | 通用 SPI 主机（支持 4 种模式） | `cd spi_master; do sim.tcl` |
| [spi_controller/](spi_controller/) | `spi_slave_top` / `spi_packet_rx` / `spi_packet_tx` / `spi_dma_*` | 带帧包校验与 DMA 的 SPI 控制器 | `cd spi_controller; do sim.tcl` |
| [i2c/](i2c/) | `i2c_master_core` / `i2c_master_top` / `i2c_slave` | I2C 主/从控制器 | `cd i2c; do sim.tcl` |
| [misc_io/](misc_io/) | `debounce` / `pulse_measure` / `pwm_gen` | 按键消抖、脉宽/周期测量、PWM 发生器 | `cd misc_io; do sim.tcl` |

### 7. 数学运算与 DSP

| 目录 | 核心模块 | 功能说明 | 仿真入口 |
|---|---|---|---|
| [dsp_math/](dsp_math/) | `cordic_pipe` / `sqrt_pipe` | 流水线 CORDIC 与开方运算器 | `cd dsp_math; do sim.tcl` |
| [newton_div/](newton_div/) | `newton_div_pipe` / `newton_div_fixed_pipe` / `newton_div_dual_pipe` | 牛顿迭代流水线除法器（单路/定点/双路） | `cd newton_div; do sim.tcl` |

### 8. 图像与视频处理

| 目录 | 核心模块 | 功能说明 | 仿真入口 |
|---|---|---|---|
| [line_buffer/](line_buffer/) | `line_buffer` / `sliding_window` | 参数化 BRAM 多行缓存 + `N x N` 2D 滑窗（支持 `ZERO` / `REPLICATE` / `MIRROR` 边界填充与自动帧尾刷新） | `cd line_buffer; do sim.tcl` |
| [video_utils/](video_utils/) | `video_timing_gen` / `video_tpg` / `video_native_to_axis` / `video_axis_to_native` | 视频时序发生器（VTG）、测试图发生器（TPG）、Native Video ↔ AXI-Stream Video 异步时钟桥 | `cd video_utils; do sim.tcl` |
| [raw10_unpack/](raw10_unpack/) | `unpack_raw` | MIPI CSI-2 RAW10 解包器 | `cd raw10_unpack; do sim.tcl` |
| [jpeg-rtl/](jpeg-rtl/) | `jpeg_422_core` / `raw2yuv_top` / `dct_2d_top` / `quantizer` / `rle_zigzag_top` / `huffman_encoder` / `jpeg_dma_top` | 完整硬件 JPEG 4:2:2 编码链路（Bayer → YUV → DCT → 量化 → ZigZag/RLE → Huffman → JFIF → DMA） | 见各子目录 `sim.tcl` |

### 9. 时序约束模板

| 目录 | 核心文件 | 功能说明 |
|---|---|---|
| [timing_constraints/](timing_constraints/) | `altera_quartus_io_template.sdc` / `xilinx_vivado_io_template.xdc` | Quartus SDC 与 Vivado XDC 常用 IO/时钟约束模板 |

---

## 核心设计笔记

下文重点总结 **`reg_slice.sv`** 与 **FWFT FIFO（异步 / 同步）** 的核心实现思路。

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
