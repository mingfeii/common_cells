# spi_controller（已重构修复 SPI Slave 全 4 模式）

本目录包含 DLP SPI 从机控制器，其中核心 [spi_slave.sv](spi_slave.sv) 已按工业级 FPGA 规范重构修复。

## 重构修复要点 (`spi_slave.sv`)

1. **彻底消除外部 `sclk` 双边沿时钟树与 `cs_n` 异步复位隐患**：
   - 原代码直接使用 `always @(posedge sclk ...)`、`always @(negedge sclk ...)` 以及 `posedge cs_n` 做异步复位，存在跨时钟域亚稳态与毛刺风险。
   - 重构后全模块统一运行在单时钟域 `sys_clk` 下，对 `sclk`、`cs_n`、`mosi` 施加两级 `(* ASYNC_REG = "TRUE" *)` 同步并检测升降沿（要求 $f_{\text{sys\_clk}} \ge 4 \times f_{\text{sclk}}$，推荐 $\ge 6\times$）。
2. **完整支持全部 4 种 SPI 模式（Mode 0 / 1 / 2 / 3）**：
   - `CPOL = control[4]`，`CPHA = control[3]`：
     - `leading_edge  = CPOL ? sclk_fall : sclk_rise`
     - `trailing_edge = CPOL ? sclk_rise : sclk_fall`
     - `sample_edge   = CPHA ? trailing_edge : leading_edge`
     - `shift_edge    = CPHA ? leading_edge  : trailing_edge`
   - `CPHA = 0` 在 `cs_n` 下降沿立即输出 MSB；`CPHA = 1` 在首个 `leading_edge` 输出 MSB，修复原版仅支持 Mode 1/3 的限制。
3. **复用本仓库 `sync_fifo_fwft`**：
   - 替代原跨时钟域 `xlib_xyz_fifoa`，完全兼容原有 `spi_slave_top.sv` 端口、`bit_length`（`control[15:11]`）及 `byte_swap32` 行为。

## 时序约束

- 详细 Vivado XDC / Quartus SDC 时序约束指南（同时涵盖 `sys_clk` 过采样方案与直接使用外部 `sclk` 时钟方案）：见 [SPI_TIMING_CONSTRAINTS.md](SPI_TIMING_CONSTRAINTS.md)。

## 仿真

- 与工业级 SPI Master 进行 Mode 0/1/2/3 全双工联调：见 [../spi_master/sim.tcl](../spi_master/sim.tcl)（在 `spi_master/` 下执行 `do sim.tcl`）。
- 原 DMA 联调：在 `spi_controller/` 下执行 `do sim_dma.tcl`。
