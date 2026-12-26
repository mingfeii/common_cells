# 工业级 UART 模块（Valid/Ready + FWFT FIFO）

本目录提供一套可直接用于 FPGA 工程的工业级 UART 收发 IP，参考标准异步串行协议规范（EIA/TIA-232-F / 16550 UART 架构），数据通路采用标准 **`valid / ready`** 握手接口，并直接复用本仓库的 [sync_fifo_fwft.sv](../sync_fifo_fwft/rtl/sync_fifo_fwft.sv) 作为收发缓冲。

---

## 一、目录结构

```text
uart/
├── rtl/
│   ├── uart_tx.sv    # 16x 过采样发送核（零气泡连续帧、可配校验/停止位）
│   ├── uart_rx.sv    # 16x 过采样接收核（2-FF 同步、假起始位滤除、三中取二判决）
│   └── uart_top.sv   # 顶层封装（集成 TX/RX sync_fifo_fwft，提供 valid/ready 流接口）
├── tb/
│   └── tb_uart.sv    # 自检 Testbench（7 组全覆盖用例）
├── sim.tcl           # QuestaSim 一键仿真脚本
├── wave.do           # QuestaSim 波形分组配置
└── README.md         # 本设计文档
```

---

## 二、总体架构

```text
  s_tx (valid/ready) ---> [TX sync_fifo_fwft (8b)] ---> [uart_tx] ---> txd
  rxd ---> [uart_rx] ---> [RX sync_fifo_fwft (10b)] ---> m_rx (valid/ready)
                          ({frame_err, parity_err, data})
```

### 波特率分频公式

采用标准 **16 倍过采样**（每 1 bit = 16 个 `tick_16x`）：

$$\mathrm{BaudRate} = \frac{f_{\mathrm{clk}}}{16 \times (N_{\mathrm{div}} + 1)}$$

（其中 $N_{\mathrm{div}}$ 为寄存器 `cfg_baud_div` 的值。）

示例（$f_{\text{clk}} = 100\text{ MHz}$）：
- `115200 bps`：`cfg_baud_div = round(100_000_000 / (16 * 115200)) - 1 = 53`（误差 0.47%）
- `921600 bps`：`cfg_baud_div = 6`（误差 2.8%，仍在 16x 接收容差范围内）

---

## 三、工业级核心设计思路

### 1. 发送核 (`uart_tx.sv`)
- **无毛刺寄存输出**：`txd` 复位为高电平（空闲态），所有位切换均在时钟沿直接寄存更新，避免组合毛刺干扰对端。
- **零气泡背靠背连续发送**：`s_ready = (state == ST_IDLE) || stop_finish`。在最后一拍停止位结束的瞬间，若 TX FWFT FIFO 中仍有下一字节，直接无缝切入下一个起始位，不浪费任何空闲周期。
- **运行时可配帧格式**：支持 8N1 / 8E1 / 8O1 / 8N2 / 8E2 / 8O2（LSB 先发）。

### 2. 接收核 (`uart_rx.sv`)
- **跨时钟域异步输入同步**：`rxd` 经两级带 `(* ASYNC_REG = "TRUE" *)` 的触发器同步（复位为 `1'b1`，防止复位释放瞬间误判起始位）。
- **假起始位滤除（False Start-Bit Rejection）**：检测到 `rxd` 下降沿后，在起始位中心（`sub_cnt == 7, 8, 9`）做三中取二判决；若结果非 `0`，立即判定为毛刺并退回 `ST_IDLE`，不会误收乱码。
- **三点多数表决抗干扰（2-of-3 Majority Voting）**：起始位、8 个数据位、校验位和停止位均在每个 bit 的正中心（第 7、8、9 个 16x 节拍）连续采样 3 次，取 `(s7 & s8) | (s8 & s9) | (s7 & s9)`，可滤除单拍电磁噪声尖峰。
- **提前结束停止位抗频偏**：`ST_STOP` 在采完中心点（第 9 拍）后立即输出字节并回到 `ST_IDLE`，留出约 37.5% bit 宽度的余量捕捉下一帧起始位下降沿，可稳定容忍收发两端 ±3% 以上的晶振频偏。

### 3. 顶层封装 (`uart_top.sv`) 与错误随路机制
- **错误标志随字节入 FIFO**：RX 侧使用 10-bit 宽的 `sync_fifo_fwft` 存储 `{rx_frame_err, rx_parity_err, rx_data}`，保证上游反压缓存多字节时，软件/逻辑读出每个字节都能精确对应其校验错/帧错状态（与工业 16550 UART 设计一致）。
- **溢出检测**：由于串口线无法反压，当 RX FIFO 已满且又有新字节到达时，拉高 1 拍 `rx_overrun_pulse` 告警，同时保护 FIFO 内已有数据不被覆盖。

---

## 四、QuestaSim 仿真运行

在 QuestaSim Transcript 中切换到 `uart/` 目录后执行：

```tcl
do sim.tcl
```

[tb_uart.sv](tb/tb_uart.sv) 自动验证以下 7 项用例并打印 `PASS tb_uart: ALL 7 TEST CASES PASSED`：
1. 8N1 连续突发回环 + RX FWFT FIFO 背压缓存；
2. 8E1（偶校验 + 1 停止位）回环；
3. 8O2（奇校验 + 2 停止位）回环；
4. 短脉冲假起始位毛刺滤除；
5. 数据位中心单拍噪声尖峰的三中取二抗干扰；
6. 校验错误与帧错误注入及随路对齐检查；
7. RX FIFO 溢出检测与已有数据保护。
