# FPGA SPI 时序约束工程指南（Vivado XDC / Quartus SDC）

在 FPGA 工程中，**SPI Slave 的时序约束**是最容易出问题的环节之一——尤其是当设计**直接使用外部 `sclk` 作为触发器时钟**时，极易出现假违例、假通过、半周期发射/采样沿配错、跨时钟域（CDC）漏约束和 `cs_n` Recovery/Removal 报错。

本文分两种主流架构给出**可直接套用的工业级约束模板**，并附带 **SPI Master 约束要点**。

---

## 一、两种 SPI Slave 架构选型对比

| 架构 | 适用场景 | 时钟树要求 | 约束难度 |
|---|---|---|---|
| **方案 A：单时钟域 `sys_clk` 过采样**（本仓库重构后的 [spi_slave.sv](spi_slave.sv)） | $f_{\mathrm{SCLK}} \le \frac{1}{6} f_{\mathrm{sys}}$（如 100 MHz 系统下 SCLK $\le 15\text{ MHz}$） | 普通 IO 即可，无需专用时钟脚 | **低**（推荐首选） |
| **方案 B：直接用外部 `sclk` 做时钟**（高速 SPI Slave） | $f_{\text{SCLK}} > 20\text{ MHz}$（如 30~80 MHz 高速接口） | `sclk` **必须**接专用时钟引脚（MRCC/SRCC/CLK） | **高**（需严格按半周期与 CDC 约束） |

---

## 二、方案 A：单时钟域 `sys_clk` 过采样 SPI Slave 约束（推荐）

重构后的 [spi_slave.sv](spi_slave.sv) 中，`sclk`、`cs_n`、`mosi` 均为普通异步输入，经 2 级 `(* ASYNC_REG = "TRUE" *)` 触发器同步到 `sys_clk`，**不需要也不应该在 `sclk` 上 `create_clock`**。

### 1. Vivado XDC 模板

```tcl
# 1. 系统时钟定义（示例 100 MHz）
create_clock -name sys_clk -period 10.000 [get_ports sys_clk]

# 2. 外部异步 SPI 输入：约束从引脚到第一级同步器的最大布线延时（优于粗暴 false_path）
#    若工具版本要求简单处理，也可直接 set_false_path -from [get_ports {sclk cs_n mosi}]
set_false_path -from [get_ports {sclk cs_n mosi}]

# 3. 锁定 MISO 输出寄存器进 IOB，减小 Tco 抖动并留足主机采样余量
set_property IOB TRUE [get_cells -hier -filter {NAME =~ *u_slave/miso_reg*}]

# 4. 约束 MISO 引脚相对 sys_clk 的最大输出路径（保证高速下 MISO 尽快到达引脚）
#    预算公式：T_sync(2~3 * T_sys) + T_co_miso + T_pcb + T_su_master < T_sclk / 2
set_max_delay -from [get_cells -hier -filter {NAME =~ *u_slave/miso_reg*}] \
              -to   [get_ports miso] 6.000 -datapath_only
```

### 2. 过采样方案的最高 SCLK 极限核算

从机在检测到 `shift_edge` 后推出 `miso`，主机在半个 SCLK 周期后的 `sample_edge` 采样 `miso`，必须满足：

$$3 \cdot T_{\mathrm{sys}} + T_{\mathrm{co,IO}} + T_{\mathrm{pcb}} + T_{\mathrm{su,master}} < \frac{T_{\mathrm{SCLK}}}{2}$$

- 示例：$T_{\mathrm{sys}} = 10\text{ ns}$，$T_{\mathrm{co,IO}} + T_{\mathrm{pcb}} + T_{\mathrm{su,master}} \approx 10\text{ ns}$，则 $\frac{T_{\mathrm{SCLK}}}{2} > 40\text{ ns} \Rightarrow f_{\mathrm{SCLK,max}} \approx 12.5\text{ MHz}$。
- 若 $f_{\mathrm{sys}} = 200\text{ MHz}$，则过采样可稳定跑到 **25~30 MHz**！

---

## 三、方案 B：直接使用外部 `sclk` 做时钟的 SPI Slave 约束（高速场景）

当你确实需要用外部 `sclk` 直接驱动寄存器（例如 SCLK = 50 MHz）时，必须按以下 **5 个步骤** 完整约束，缺一不可：

### 1. 时钟定义与物理引脚规则

```tcl
# 假设外部 SPI SCLK = 50 MHz (周期 20 ns)，系统时钟 = 100 MHz (10 ns)
create_clock -name sys_clk  -period 10.000 [get_ports sys_clk]
create_clock -name spi_sclk -period 20.000 [get_ports sclk]

# 强烈要求：sclk 硬件上必须连到 FPGA 专用时钟引脚（MRCC/SRCC/GCLK）。
# 若板子已画死在普通 IO 上，Vivado 需临时放行（会引入较大时钟偏斜，慎用）：
# set_property CLOCK_DEDICATED_ROUTE FALSE [get_nets sclk_IBUF]
```

### 2. 异步时钟域（CDC）约束

**切忌盲目只写一行 `set_clock_groups -asynchronous` 了事！**
- 如果 `sclk` 域和 `sys_clk` 域之间使用了**异步 FIFO（如 Gray 码指针）**：
  - 必须对 Gray 码跨时钟总线加 `set_max_delay -datapath_only`，限制跨时钟域偏斜小于源时钟周期（防止多 bit 同时变化被错采）；
  - 仅对真正的单 bit 同步器/无关路径设异步或 false_path。

```tcl
# 示例：对两级同步器入口设最大路径延时（比纯 false_path 更安全）
set_max_delay -datapath_only -from [get_clocks spi_sclk] -to [get_clocks sys_clk] 8.000
set_max_delay -datapath_only -from [get_clocks sys_clk]  -to [get_clocks spi_sclk] 8.000
```

### 3. 输入延时约束 `set_input_delay`（最容易配错半周期！）

以最常用的 **SPI Mode 0 (CPOL=0, CPHA=0)** 或 **Mode 3 (CPOL=1, CPHA=1)** 为例：
- **主机在 `sclk` 下降沿发射 `mosi`**；
- **FPGA 从机在 `sclk` 上升沿采样 `mosi`**。

因此 `set_input_delay` **必须加 `-clock_fall`**，告诉 STA 工具“数据是在下降沿发出来的，到下一个上升沿只有半个周期（10 ns）”！

```tcl
# 假设外部主机器件手册参数：
#   Tco_max = 4.0 ns, Tco_min = 1.0 ns, 板级走线偏斜 Tpcb = ±0.3 ns
# Mode 0 / Mode 3（主机下降沿发、从机上升沿采）：必须加 -clock_fall !
set_input_delay -clock spi_sclk -clock_fall -max 4.300 [get_ports {mosi cs_n}]
set_input_delay -clock spi_sclk -clock_fall -min 0.700 [get_ports {mosi cs_n}]

# 若为 Mode 1 / Mode 2（主机上升沿发、从机下降沿采）：去掉 -clock_fall
# set_input_delay -clock spi_sclk -max 4.300 [get_ports {mosi cs_n}]
# set_input_delay -clock spi_sclk -min 0.700 [get_ports {mosi cs_n}]
```

> **常见坑点**：如果 Mode 0 漏写了 `-clock_fall`，Vivado 会以为数据是上升沿发、下一个上升沿采（整周期 20 ns），导致建立时间被乐观高估一倍、保持时间分析完全错位！

### 4. 输出延时约束 `set_output_delay`（MISO）

同样以 **Mode 0 / Mode 3** 为例：
- **FPGA 从机在 `sclk` 下降沿（`negedge sclk`）更新 `miso`**；
- **主机在下一个 `sclk` 上升沿采样 `miso`**（半周期 10 ns 路径）。

```tcl
# 假设外部主机采样要求：Tsu_master = 3.0 ns, Th_master = 1.0 ns, Tpcb = ±0.3 ns
# Mode 0 / Mode 3：主机在上升沿采样（不加 -clock_fall）
set_output_delay -clock spi_sclk -max  3.300 [get_ports miso]
set_output_delay -clock spi_sclk -min -1.300 [get_ports miso]

# 锁定 MISO 寄存器进 IOB（对高速 SPI Slave 极其关键！）
set_property IOB TRUE [get_cells -hier -filter {NAME =~ *miso_reg*}]

# 若为 Mode 1 / Mode 2（主机在下降沿采样）：加 -clock_fall
# set_output_delay -clock spi_sclk -clock_fall -max  3.300 [get_ports miso]
# set_output_delay -clock spi_sclk -clock_fall -min -1.300 [get_ports miso]
```

> 注意：`-min` 参数在 XDC/SDC 中等于 **$-T_{\text{hold,master}} + T_{\text{pcb,min}}$**，通常是**负值**！很多人把正数直接填进 `-min` 导致工具疯狂报 Hold 违例。

### 5. `cs_n` 异步复位的 Recovery / Removal 坑

如果旧代码写了 `always @(posedge sclk or posedge cs_n)`：
- 工具会把 `cs_n` 当作异步复位，检查 `cs_n` 撤销（拉低）到首个 `sclk` 上升沿的 **Recovery/Removal** 时序；
- 在 SPI 协议中，主机拉低 `cs_n` 后会等待 $t_{\mathrm{CS,setup}}$（通常 $\ge \frac{1}{2} T_{\mathrm{SCLK}}$）才发第一个 `sclk`，远大于触发器 Recovery 时间；
- 但因为 `cs_n` 往往未走专用时钟/复位网络，布线延迟大，常出现虚假 Recovery 报错。若协议能保证 $t_{\mathrm{CS,setup}} \ge 10\text{ ns}$，可对 `cs_n` 到异步复位端加 `set_false_path -from [get_ports cs_n]`，但**根本解法还是避免用 `cs_n` 做异步复位**（改用过采样同步或状态机门控）。

---

## 四、附：SPI Master 约束模板（对应 `spi_master/`）

对于本仓库的 [spi_master_top.sv](../spi_master/rtl/spi_master_top.sv)，`sclk` 是由 `clk` 分频寄存器生成的，可用 `create_generated_clock` 约束：

```tcl
# 示例：clk = 100 MHz, cfg_clk_div = 4 -> f_sclk = 100 / (2 * 5) = 10 MHz
create_clock -name sys_clk -period 10.000 [get_ports clk]
create_generated_clock -name spi_sclk_out \
    -source [get_pins u_master/u_core/sclk_reg/C] \
    -divide_by 10 \
    [get_ports sclk]

# 锁定输出寄存器进 IOB，减小 sclk/mosi/cs_n 之间的偏斜
set_property IOB TRUE [get_ports {sclk mosi cs_n[*]}]

# 按外部从机手册填写建立/保持与 Tco（Mode 0 示例）
set_output_delay -clock spi_sclk_out -max  5.000 [get_ports {mosi cs_n[*]}]
set_output_delay -clock spi_sclk_out -min -2.000 [get_ports {mosi cs_n[*]}]
set_input_delay  -clock spi_sclk_out -clock_fall -max 8.000 [get_ports miso]
set_input_delay  -clock spi_sclk_out -clock_fall -min 1.000 [get_ports miso]
```

> **Quartus SDC 语法说明**：上述 `create_clock`、`create_generated_clock`、`set_input_delay`、`set_output_delay`、`set_false_path`、`set_max_delay` 与 Quartus TimeQuest SDC 语法几乎完全一致（仅将 Vivado 的 `-datapath_only` 和 `set_property IOB TRUE` 替换为 Quartus 的 `FAST_OUTPUT_REGISTER ON` 即可）。
