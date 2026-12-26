# 工业级 I2C Master 模块（UM10204 规范 + Valid/Ready + FWFT FIFO）

本目录提供一套严格遵循 **NXP UM10204（I2C-bus specification and user manual）** 的工业级 FPGA I2C 主机 IP，采用 **`valid / ready` 命令流 + 读数据流** 架构，并复用本仓库的 [sync_fifo_fwft.sv](../sync_fifo_fwft/rtl/sync_fifo_fwft.sv) 实现多字节事务一键排队与无损反压。

参考规范：本目录 [UM10204.pdf](UM10204.pdf)（§3.1 协议机制、§5 电气与时序参数）。

---

## 一、目录结构

```text
i2c/
├── rtl/
│   ├── i2c_master_core.sv     # UM10204 I2C 主机核心状态机（四相定时、时钟延展、仲裁检测）
│   ├── i2c_master_top.sv      # 主机顶层封装（集成 CMD/RX sync_fifo_fwft）
│   └── i2c_slave.sv           # UM10204 I2C 从机（valid/ready 双向流 + 自动时钟延展）
├── tb/
│   ├── tb_i2c.sv              # Master 单元测试（含行为从机 + 仲裁丢失注入）
│   └── tb_i2c_master_slave.sv # Master <-> Slave 硬件互连闭环测试
├── sim.tcl                    # QuestaSim 一键仿真脚本（支持 loopback / master / all）
├── wave.do                    # Master 单元测试波形配置
├── wave_ms.do                 # Master <-> Slave 闭环波形配置
└── README.md                  # 本设计文档
```

---

## 二、总体架构

```text
  s_cmd (valid/ready) ---> [CMD sync_fifo_fwft (12b)] ---> [i2c_master_core] <==> IOBUF (SCL / SDA)
  m_rx  (valid/ready) <--- [RX  sync_fifo_fwft ( 9b)] <--- [i2c_master_core]
```

### SCL 频率分频公式

每个 SCL 周期均匀划分为 **4 个四分之一周期（Q0 / Q1 / Q2 / Q3）**：

$$f_{\mathrm{SCL}} = \frac{f_{\mathrm{clk}}}{4 \times (N_{\mathrm{div}} + 1)}$$

（其中 $N_{\mathrm{div}}$ 为寄存器 `cfg_clk_div` 的值。）

示例（$f_{\text{clk}} = 100\text{ MHz}$）：
- **Standard-mode (100 kHz)**：`cfg_clk_div = 249`
- **Fast-mode (400 kHz)**：`cfg_clk_div = 62`
- **Fast-mode Plus (1 MHz)**：`cfg_clk_div = 24`

---

## 三、UM10204 工业级核心设计思路

### 1. 标准开漏三态接口（直接对接 FPGA IOBUF）
I2C 为线与（Wired-AND）开漏总线，绝不能由逻辑直接输出高电平驱动总线。模块对外提供标准三态拆分组：
- `scl_o = 1'b0`、`sda_o = 1'b0` 恒定接地；
- `scl_t / sda_t = 1'b1` 表示释放总线（高阻，由外部上拉电阻拉高），`1'b0` 表示主动拉低。
- 顶层 FPGA 实例化 Xilinx `IOBUF` 示例：
  ```systemverilog
  IOBUF u_scl_iobuf (.I(scl_o), .T(scl_t), .O(scl_i), .IO(i2c_scl_pin));
  IOBUF u_sda_iobuf (.I(sda_o), .T(sda_t), .O(sda_i), .IO(i2c_sda_pin));
  ```

### 2. 输入同步与数字毛刺滤波（UM10204 Spike Suppression）
`scl_i` 和 `sda_i` 先经过两级 `(* ASYNC_REG = "TRUE" *)` 同步器，再经过 3 拍一致滤波（`3'b111` 置 `1`、`3'b000` 置 `0`，其余保持），有效滤除总线上缓慢上升沿与高频噪声毛刺，防止误触发时钟延展或仲裁丢失。

### 3. 四相定时引擎（天然满足 Setup/Hold 时序）
- **Q0（SCL 低前半段）**：在 SCL 拉低后切换 SDA，天然保证数据保持时间 $t_{\text{HD;DAT}}$。
- **Q1（SCL 低后半段）**：保持 SDA 稳定，天然保证数据建立时间 $t_{\text{SU;DAT}}$。
- **Q2（SCL 高前半段）**：释放 SCL，等待实际总线 `scl_filt == 1` 后开始计时；计时结束时在 SCL 高电平正中采样 `sda_filt` 并检查仲裁。
- **Q3（SCL 高后半段）**：维持高电平宽度 $t_{\text{HIGH}}$，随后拉低 SCL 进入下一 bit。

### 4. 完整协议特性
- **Repeated START (`Sr`，UM10204 §3.1.10)**：内部维护 `bus_active` 标志；当总线已占用时再次收到 `CMD_START`，自动执行 `SCL=0 -> SDA=1 -> SCL=1 -> SDA=0` 序列生成重复起始条件，无需先发 STOP。
- **从机时钟延展（Clock Stretching，UM10204 §3.1.9）**：凡是主机释放 `scl_t = 1` 的高电平状态（`ST_START_2` / `ST_BIT_Q2` / `ST_STOP_2`），若 `scl_filt == 0`（从机仍拉低 SCL），四分之一周期定时器自动暂停等待，直到从机释放 SCL。
- **多主机仲裁丢失检测（Arbitration Lost，UM10204 §3.1.8）**：主机在写数据位或 START 建立阶段释放 `sda_t = 1` 时，若在 SCL 高电平采样到 `sda_filt == 0`，说明另一主机赢得了总线；本机立即释放 `scl_t = 1, sda_t = 1`、清零 `bus_active` 并发出 1 拍 `arb_lost_pulse`。
- **总线空闲保护 ($t_{\text{BUF}}$)**：STOP 释放 SDA 后自动等待一个四分之一周期保护时间再回到 `ST_IDLE`。

---

## 四、命令流编程示例（Combined Format 寄存器读）

命令编码（`s_cmd_op[2:0]`）：

| 操作码 | 名称 | 说明 |
|---|---|---|
| `3'd0` | `CMD_START` | 总线空闲时发 `START`，总线占用时自动发 `Repeated START (Sr)` |
| `3'd1` | `CMD_WRITE` | 发送 `s_cmd_data[7:0]` 并采样从机 ACK/NACK（NACK 时触发 `nack_pulse`） |
| `3'd2` | `CMD_READ_ACK` | 读取 1 字节并回发主机 `ACK (0)`，数据与 `s_cmd_last` 写入 RX FIFO |
| `3'd3` | `CMD_READ_NACK` | 读取 1 字节并回发主机 `NACK (1)`（通常用于读突发最后一字节） |
| `3'd4` | `CMD_STOP` | 发送 `STOP (P)` 并释放总线 |

示例：从地址 `0x50` 的从机寄存器 `0x10` 连续读 2 字节，只需一次性向 `s_cmd` 推入 8 条命令：
1. `CMD_START`
2. `CMD_WRITE` (`{7'h50, 1'b0}`)
3. `CMD_WRITE` (`8'h10`)
4. `CMD_START`（自动生成 `Sr`）
5. `CMD_WRITE` (`{7'h50, 1'b1}`)
6. `CMD_READ_ACK` (`last = 0`)
7. `CMD_READ_NACK` (`last = 1`)
8. `CMD_STOP`

随后直接从 `m_rx_valid / m_rx_ready` 接口按顺序取走 2 个字节即可；若下游反压导致 RX FIFO 满，主机核心会自动在下一条 `CMD_READ_*` 前暂停，绝不丢数。

---

## 五、I2C 从机 (`i2c_slave.sv`) 实现思路

[i2c_slave.sv](rtl/i2c_slave.sv) 同样严格遵循 UM10204，可直接用于 FPGA 寄存器配置从口或 MCU/SoC 通信从机：

1. **统一开漏三态接口 + 同步/毛刺滤波**：与主机一致，`scl_i`/`sda_i` 经过 2-FF 同步 + 3 拍数字滤波，利用滤波后的边沿检测 `START`、`Repeated START`、`STOP` 以及 SCL 升降沿。
2. **双向 `valid / ready` 数据流接口**：
   - **主写从收 (`m_rx_valid / m_rx_ready / m_rx_data / m_rx_first`)**：每收完 1 字节推给后端，`m_rx_first` 标出 `START/Sr` 后的首字节（方便直接作为寄存器地址指针）。
   - **主读从发 (`s_tx_valid / s_tx_ready / s_tx_data`)**：可直接对接寄存器读逻辑或 `sync_fifo_fwft`。
3. **自动硬件时钟延展（带防伪 START 释放保护）**：
   - 当 `cfg_stretch_en == 1` 且后端 `m_rx_ready == 0` 或前端 `s_tx_valid == 0` 时，从机自动拉低 `scl_t <= 1'b0` 暂停主机；
   - 一旦流恢复就绪，从机先驱动目标 `sda_t` 并保持 `scl_t = 0` 延时数拍（`ST_RX_REL` / `ST_TX_REL`，保证 $t_{\text{SU;DAT}}$ 建立时间且彻底杜绝 SDA 与 SCL 同步变化触发伪 START），然后再释放 `scl_t <= 1'b1`。

---

## 六、QuestaSim 仿真运行

在 QuestaSim Transcript 中切换到 `i2c/` 目录后执行：

```tcl
do sim.tcl                    ;# 默认运行 Master <-> Slave 硬件互连闭环 (wave_ms.do)
set MODE master;   do sim.tcl ;# 运行 Master 单元测试 (含仲裁丢失注入，wave.do)
set MODE all;      do sim.tcl ;# 依次跑完两个 Testbench
```

两套自检仿真覆盖：
- [tb_i2c_master_slave.sv](tb/tb_i2c_master_slave.sv)（**5/5 PASS**）：真实 `i2c_master_top` 与 `i2c_slave` 经开漏线与总线互连，验证多字节写、Repeated START 读、**读写双方向真实硬件时钟延展**、错误地址 NACK。
- [tb_i2c.sv](tb/tb_i2c.sv)（**5/5 PASS**）：多字节突发写、Repeated START 读、从机时钟延展、NACK 检测、多主机仲裁丢失检测（`arb_lost_pulse`）。
