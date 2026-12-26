# 工业级 SPI Master 模块（全 4 模式 + Valid/Ready + FWFT FIFO）

本目录提供一套通用、工业级、可直接用于 FPGA 工程的 **全双工 SPI Master IP**，支持 **全部 4 种 SPI 模式（Mode 0/1/2/3）**、多片选（`NUM_CS`）、可配数据位宽与位序（MSB/LSB-first），数据流采用标准 **`valid / ready`** 握手并复用本仓库的 [sync_fifo_fwft.sv](../sync_fifo_fwft/rtl/sync_fifo_fwft.sv)。

---

## 一、目录结构

```text
spi_master/
├── rtl/
│   ├── spi_master_core.sv  # 全双工 SPI Master 核心状态机（Mode 0/1/2/3、多 CS、连续突发）
│   └── spi_master_top.sv   # 顶层封装（集成 TX/RX sync_fifo_fwft，提供 valid/ready 流接口）
├── tb/
│   └── tb_spi_master.sv    # 硬件闭环 Testbench（直连 spi_controller/spi_slave.sv 实测全 4 模式）
├── sim.tcl                 # QuestaSim 一键仿真脚本
├── wave.do                 # QuestaSim 分组波形配置
└── README.md               # 本设计文档
```

---

## 二、总体架构与核心设计思路

```text
  s_tx (valid/ready: {last, cs, data}) --> [TX sync_fifo_fwft] --> [spi_master_core] <==> SCLK/MOSI/MISO/CS_N
  m_rx (valid/ready: {last, data})     <-- [RX sync_fifo_fwft] <-- [spi_master_core]
```

### 1. SCLK 分频公式

$$f_{\mathrm{SCLK}} = \frac{f_{\mathrm{clk}}}{2 \times (N_{\mathrm{div}} + 1)}$$

（其中 $N_{\mathrm{div}}$ 为寄存器 `cfg_clk_div` 的值。）

### 2. 统一四模式（Mode 0 / 1 / 2 / 3）状态机设计

不按 4 种模式写 4 套重复逻辑，而是抽象为统一的 **Leading Edge（前沿：`~CPOL`）** 与 **Trailing Edge（后沿：`CPOL`）**：

| SPI Mode | CPOL | CPHA | 空闲 SCLK | 前沿 (`ST_LEAD`) | 后沿 (`ST_TRAIL`) | 首比特 MOSI 驱动时机 |
|---|---|---|---|---|---|---|
| Mode 0 | `0` | `0` | 低 (`0`) | 上升沿采样 MISO | 下降沿切换 MOSI | `cs_n` 拉低时（`ST_CS_SETUP` 前） |
| Mode 1 | `0` | `1` | 低 (`0`) | 上升沿驱动 MOSI | 下降沿采样 MISO | 首个上升沿 |
| Mode 2 | `1` | `0` | 高 (`1`) | 下降沿采样 MISO | 上升沿切换 MOSI | `cs_n` 拉低时（`ST_CS_SETUP` 前） |
| Mode 3 | `1` | `1` | 高 (`1`) | 下降沿驱动 MOSI | 上升沿采样 MISO | 首个下降沿 |

### 3. 工程级时序与流控特性
- **完整片选建立/保持时间**：在首个 SCLK 边沿前自动插入 1 个半周期 `ST_CS_SETUP`，最后一个边沿后自动插入 1 个半周期 `ST_CS_HOLD` 再拉高 `cs_n`。
- **多字连续片选突发（`s_tx_last`）**：`s_tx_last == 0` 时保持 `cs_n` 为低并无缝衔接到下一字（适合 Flash/ADC/传感器多字节读写）；`s_tx_last == 1` 时在发完本字后释放 `cs_n`。
- **无损全双工 RX 反压**：核心在 `ST_IDLE` / `ST_WAIT_NXT` 处检查 `rx_can_accept = !m_rx_valid || m_rx_ready`，当 RX FIFO 满时自动暂停发起下一字传输，绝不丢数。

---

## 三、QuestaSim 仿真运行

在 QuestaSim Transcript 中切换到 `spi_master/` 目录后执行：

```tcl
do sim.tcl
```

[tb_spi_master.sv](tb/tb_spi_master.sv) 将 `spi_master_top` 与重构后的 [../spi_controller/spi_slave.sv](../spi_controller/spi_slave.sv) 真实引脚直连，自动验证 5 项用例并打印 `PASS tb_spi_master: ALL 5 TEST CASES PASSED`：
1. **Mode 0 (0,0)**：3 字连续 `cs_n` 全双工突发；
2. **Mode 1 (0,1)**：3 字连续 `cs_n` 全双工突发；
3. **Mode 2 (1,0)**：3 字连续 `cs_n` 全双工突发；
4. **Mode 3 (1,1)**：3 字连续 `cs_n` 全双工突发；
5. **多片选 `cs_n[1]` + LSB-first** 全双工环回。

---

## 四、时序约束参考

- SPI Master（`create_generated_clock` / `IOB`）与 SPI Slave（过采样 vs 直接 `sclk` 时钟）完整 XDC/SDC 约束模板，见 [../spi_controller/SPI_TIMING_CONSTRAINTS.md](../spi_controller/SPI_TIMING_CONSTRAINTS.md)。
