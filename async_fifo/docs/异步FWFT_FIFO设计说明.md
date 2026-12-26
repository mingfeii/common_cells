# 异步 FWFT FIFO 设计说明（BRAM 友好 + `used_words` + `almost_full`）

本文说明本工程新增的 **BRAM 友好型异步 FWFT（First-Word Fall-Through）FIFO**（[async_fifo_fwft.sv](../rtl/fwft/async_fifo_fwft.sv) 与 [fifo_sync_mem.sv](../rtl/fwft/fifo_sync_mem.sv)）的设计原理、零气泡机制、`used_words` / `almost_full` 实现以及仿真验证方法。

---

## 一、为什么需要单独设计异步 FWFT 版本？

原 Style #1 / Style #2 使用的 [fifo_mem.sv](../rtl/common/fifo_mem.sv) 采用 `assign rdata = mem[raddr];`（组合异步读）：
1. **无法映射到 FPGA BRAM / ASIC 同步 SRAM**（只能用 LUTRAM 或大量寄存器，大深度时面积和功耗不可接受）。
2. **`rdata` 没有输出寄存器**：读端直接挂着大位宽多路选择器，时序差且指针切换时存在毛刺。

而在实际 FPGA 工程中，BRAM 的读端口是**同步读（1 拍读延迟）**的。为了让同步读 BRAM 依然对外呈现 **FWFT（只要 `!rempty`，队首数据已经稳定摆在 `rdata` 上，0 拍读延迟）**，需要在读时钟域增加一层极简的 **预取输出控制（Prefetch Stage）**。

---

## 二、总体架构

```text
  wclk 域                         同步读 BRAM (fifo_sync_mem)         rclk 域 (FWFT 预取控制)
  +------------------+            +------------------------+          +-----------------------+
  | s1_write_ptr     |---waddr--->| mem[waddr] <= wdata    |          | core_rinc =           |
  |  - wfull         |            |                        |          |   !core_empty &&      |
  |  - almost_full   |            | if (core_rinc)         |---rdata->|   (!out_valid ||      |
  |  - used_words    |            |   rdata <= mem[raddr]  |          |    user_r_fire)       |
  +--------+---------+            +-----------+------------+          +-----------+-----------+
      wgray|  ^synced_rgray                   ^ raddr                             |
           v  |                               |                                   v
      [gray_sync x2]               +----------+-----------+             out_valid -> !rempty
                                   | s1_read_ptr          |
                                   |  (core_empty, rgray) |
                                   +----------------------+
```

核心思路：**直接把同步读 BRAM 自带的输出寄存器 `rdata` 当作 FWFT 的输出级**，只需额外增加 **1 bit 寄存器 `out_valid`** 来标记 `rdata` 中当前是否有未消费的有效数据：

```systemverilog
assign user_r_fire = rinc && out_valid;
assign core_rinc   = !core_empty && (!out_valid || user_r_fire);
assign rempty      = !out_valid;

always @(posedge rclk or negedge rrst_n) begin
    if (!rrst_n) begin
        out_valid <= 1'b0;
    end else if (core_rinc) begin
        out_valid <= 1'b1;
    end else if (user_r_fire) begin
        out_valid <= 1'b0;
    end
end
```

---

## 三、五种关键场景逐拍分析

1. **空 FIFO -> 首字自动落出（First-Word Fall-Through）**：
   - 初始 `out_valid = 0`（`rempty = 1`）。
   - 写域写入 Word 0 后，经两级 `gray_sync` 同步到读域使 `core_empty` 变为 `0`。
   - 此时 `!core_empty && !out_valid` 成立，`core_rinc` 自动拉高 1 拍 -> BRAM 在该拍把 Word 0 锁入 `rdata`，同时 `rgray` 前进 1 步、`out_valid <= 1`（`rempty <= 0`）。
   - 下一拍下游无需先发 `rinc`，`rdata` 上就已经稳稳放着 Word 0。
2. **下游暂不读取（`out_valid == 1, rinc == 0`）**：
   - `user_r_fire = 0`，`core_rinc = 0`，BRAM 的 `read_en = 0`，`rdata` 保持当前 Word 0 不变。
3. **背靠背连续读取（零气泡 100% 吞吐）**：
   - 当 `out_valid == 1`、`rinc == 1` 且 `!core_empty` 时，`user_r_fire = 1` 且 `core_rinc = 1` 同时成立。
   - 下游在当前时钟沿取走 `rdata`（Word 0）的**同一拍**，BRAM 同步把 Word 1 锁进 `rdata`，`out_valid` 保持 `1`——实现 **每拍 1 字、零气泡**！
4. **读空最后一字（`out_valid == 1, rinc == 1, core_empty == 1`）**：
   - `core_rinc = 0`，`user_r_fire = 1` -> `out_valid <= 0`（`rempty <= 1`）。
5. **有效容量说明**：
   - 当 Word 0 被预取到 `rdata` 后，`rgray` 已前进 1 步，写域会看到 BRAM 腾出 1 个空位。
   - 因此 `rclk` 运行时最大在途容量为 **`DEPTH + 1`**（BRAM 中 `DEPTH` 个 + 预取输出寄存器中 1 个）；若 `rclk` 停振无预取，则容量为 `DEPTH`。

---

## 四、为什么永远不会发生 BRAM 同地址读写冲突？

- **读追写**：`core_rinc` 仅在 `!core_empty`（`rgray != synced_wgray`）时有效，此时写指针早在至少 2 个 `rclk` 周期前就已经越过了当前 `raddr`。
- **写追读（满回绕）**：写满回绕使 `waddr == raddr` 时，`wfull` 必为 `1`，`mem_write_en = winc && !wfull = 0`；直到读端完成 `core_rinc` 将 `mem[raddr]` 锁入 `rdata` 且新的 `rgray` 经两级 `wclk` 同步后，`wfull` 才会释放。
- 因此 `write_en` 与 `read_en` 绝不可能同时访问同一地址，可直接安全映射到任何 FPGA Simple Dual-Port BRAM。

---

## 五、`used_words` 与 `almost_full` 设计原理

在 [s1_write_ptr.sv](../rtl/style1/s1_write_ptr.sv) 中统一实现了写时钟域的已存字数与将满标志（同时服务 `async_fifo_style1` 与 `async_fifo_fwft`）：

1. **Gray 转 Binary 相减求 `used_words`**：
   - 在写时钟域 `wclk` 中，将两级同步后的读灰码指针 `synced_rgray` 还原为二进制 `synced_rbin`：
     $$N_{\mathrm{used}} = \mathrm{wbin} - \mathrm{rbin}_{\mathrm{sync}}$$
   - 因为 `wbin` 与 `synced_rbin` 均为 `(ADDR_WIDTH + 1)` 位无符号数，回绕时自动满足模运算，结果精确落在 `[0, DEPTH]`。
2. **保守性（Pessimistic）保证绝不漏报**：
   - 由于 `synced_rgray` 比真实读指针滞后 2 个 `wclk` 周期，`used_words` 只会**略微偏大**（偏保守），绝不会偏小。
3. **寄存型 `almost_full`**：
   - 通过参数 `ALMOST_FULL_THRESH`（默认 `DEPTH - 1`）比较 `wbin_next - synced_rbin >= ALMOST_FULL_THRESH` 并寄存输出，零毛刺、无组合长路径。
   - **工程用法**：若上游流水线从看到反压到真正停写有 $K$ 拍延迟，只需设置 `ALMOST_FULL_THRESH = DEPTH - K`，即可保证绝不溢出。

---

## 六、QuestaSim 仿真

在 `async_fifo/` 目录下打开 QuestaSim Transcript 执行：

```tcl
do sim.tcl
```

[tb_async_fifo_fwft.sv](../tb/tb_async_fifo_fwft.sv) 会自动验证复位、单字 FWFT 自动落出与保持、零气泡满深度突发、`used_words` / `almost_full` 阈值、随机读写、停读时钟及中途复位恢复；`wave_fwft.do` 已将 `used_words`、`almost_full`、`out_valid`、`core_empty`、`core_rinc` 分组展示。
