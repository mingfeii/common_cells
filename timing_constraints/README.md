# FPGA Input / Output Delay 时序约束实战教程（Altera Quartus SDC & Xilinx Vivado XDC）

很多 FPGA 工程师写 RTL 很顺手，但一碰到 `set_input_delay` 和 `set_output_delay` 就发懵——尤其是看到 `-min` 要填负数、源同步要建虚拟时钟（Virtual Clock）、DDR 要配 `-clock_fall -add_delay` 和伪路径时。

本教程面向 **Altera / Intel FPGA（Quartus TimeQuest SDC）为主，同时给出 Xilinx / AMD FPGA（Vivado XDC）对照**，用最直观的物理模型帮你彻底打通 I/O 时序约束。

---

## 一、核心心法：为什么要有 `set_input_delay` / `set_output_delay`？

静态时序分析工具（Quartus TimeQuest / Vivado STA）**只能看见 FPGA 内部**，完全看不见芯片外面的外设（ADC、PHY、Sensor、SRAM、MCU）以及 PCB 板上的走线延时。

为了让工具把“外部芯片 -> PCB -> FPGA 内部触发器”当成一条完整的同步路径来检查 Setup（建立时间）和 Hold（保持时间），你必须把**芯片外部的延时信息**翻译成两个数字告诉工具：
- **`set_input_delay`**：告诉工具“数据从外部芯片出发，经过外部器件 $T_{\text{co}}$ 和 PCB 走线，**到达 FPGA 输入引脚时已经消耗了多少时间**（最大多少 `-max`，最小多少 `-min`）”。
- **`set_output_delay`**：告诉工具“数据离开 FPGA 输出引脚后，还要经过 PCB 走线并满足外部芯片的建立/保持时间，**FPGA 外部还需要预留多少时间**（最大多少 `-max`，最小多少 `-min`）”。

---

## 二、`set_input_delay` 彻底讲透

### 物理路径模型

```text
         外部芯片 (Launch)               PCB 走线                FPGA 内部 (Capture)
   +-----------------------+                                 +-----------------------+
   |  Ext FF (Tco_min/max) |---[ T_data_pcb (min/max) ]----->| PIN ---> [Logic] -> FF|
   |           ^           |                                 |                     ^ |
   +-----------|-----------+                                 +---------------------|-+
               | T_clk_ext                                                         | T_clk_fpga
         [板级晶振 / 外部源时钟] ---------------------------------------------------+
```

### 1. 通用公式（System-Synchronous 系统同步，外设与 FPGA 共用板级晶振）

设板级时钟到外部芯片的走线延时为 $T_{\text{clk,ext}}$，到 FPGA 引脚的走线延时为 $T_{\text{clk,fpga}}$，数据线 PCB 延时为 $T_{\text{data,pcb}}$：

$$T_{\mathrm{in,max}} = T_{\mathrm{co,max}} + T_{\mathrm{data,pcb,max}} + (T_{\mathrm{clk,ext,max}} - T_{\mathrm{clk,fpga,min}})$$

$$T_{\mathrm{in,min}} = T_{\mathrm{co,min}} + T_{\mathrm{data,pcb,min}} + (T_{\mathrm{clk,ext,min}} - T_{\mathrm{clk,fpga,max}})$$

> **快速记忆**：
> - **`-max` 管 Setup（越慢越危险）**：数据走最慢（$T_{\text{co,max}} + T_{\text{data,max}}$），外部时钟最慢、FPGA 时钟最快。
> - **`-min` 管 Hold（越快越危险）**：数据走最快（$T_{\text{co,min}} + T_{\text{data,min}}$），外部时钟最快、FPGA 时钟最慢。
> - 如果时钟线等长（$T_{\text{clk,ext}} \approx T_{\text{clk,fpga}}$），直接简化为：
>   - `max = Tco_max + Tpcb_max`
>   - `min = Tco_min + Tpcb_min`

#### 例题 1（系统同步输入）
100 MHz（10 ns）系统，外部芯片 $T_{\text{co}} \in [1.5, 4.5]\text{ ns}$，PCB 走线 $T_{\text{data,pcb}} \in [0.4, 0.8]\text{ ns}$，时钟走线等长偏斜 $\pm 0.1\text{ ns}$：
- `max = 4.5 + 0.8 + 0.1 = 5.4 ns`
- `min = 1.5 + 0.4 - 0.1 = 1.8 ns`

```tcl
# 虚拟时钟代表“驱动外部芯片的时钟”（与 FPGA 内部时钟同周期，但不包含 FPGA 内部时钟树延时）
create_clock -name virt_sys_clk -period 10.000
set_input_delay -clock virt_sys_clk -max 5.400 [get_ports {din[*]}]
set_input_delay -clock virt_sys_clk -min 1.800 [get_ports {din[*]}]
```

> **为什么推荐建一个虚拟时钟 `virt_sys_clk`？**
> 如果你直接把 `set_input_delay` 绑在 FPGA 端口的 `sys_clk` 上，工具会把 FPGA 内部时钟树延时（Clock Network Delay）也错误地算到外部发射时钟上！用虚拟时钟可以把“外部发射时钟”和“FPGA 内部捕获时钟”干净分离，是 Altera TimeQuest 官方手册（AN433）最推荐的标准写法。

---

### 2. 源同步输入（Source-Synchronous：外设同时送来 `rx_clk` + `rx_data`）

常见于 Camera (DVP/BT1120)、ADC、以太网 RGMII RX、高速 LVDS。外部芯片手册通常直接给出**数据相对随路时钟的偏斜（Skew）或建立/保持窗口**：

#### 情况 2A：边沿对齐（Edge-Aligned，如 RGMII / 多数 ADC）
数据跳变沿与 `rx_clk` 边沿对齐，手册给出偏斜范围 $T_{\text{skew}} \in [-0.5, +0.5]\text{ ns}$（数据最晚晚于时钟 0.5 ns，最早早于时钟 0.5 ns）：
- `max = +0.5 ns`
- `min = -0.5 ns`（**此时 `-min` 是负数！** 表示数据可能比时钟沿提前 0.5 ns 就变了）
- FPGA 内部通常用 **PLL 将 `rx_clk` 移相 90°**（或用 IO 延时链）来对齐数据窗口中心！

#### 情况 2B：中心对齐（Center-Aligned，时钟沿正对数据正中间）
手册直接给出数据在时钟沿前的建立时间 $T_{\text{su,before}}$ 和时钟沿后的保持时间 $T_{\text{h,after}}$（例如 100 MHz / 10 ns 周期，$T_{\text{su,before}} = 3.0\text{ ns}$，$T_{\text{h,after}} = 3.0\text{ ns}$）：
- 数据最晚在时钟沿前 $T_{\text{su,before}}$ 稳定 $\Rightarrow$ 相对**上一个**时钟沿已经过去了 $T - T_{\text{su,before}}$：
  - `max = T - T_su_before = 10.0 - 3.0 = 7.0 ns`
- 数据最早在时钟沿后 $T_{\text{h,after}}$ 才变化：
  - `min = T_h_after = 3.0 ns`

---

### 3. 源同步 DDR 输入（上升沿和下降沿都采数据，如 RGMII RX）

DDR 必须写**两组** `set_input_delay`（上升沿一组，下降沿加 `-clock_fall -add_delay` 一组），并且用 `set_false_path` 切掉不存在的跨沿关系：

```tcl
# 示例：125 MHz (8 ns) 边沿对齐 RGMII RX，Skew = ±0.5 ns，FPGA 内部 PLL 移相 90° (2 ns)
create_clock -name rx_clk      -period 8.000 [get_ports rx_clk]
create_clock -name virt_rx_clk -period 8.000

# 上升沿发射的数据
set_input_delay -clock virt_rx_clk -max  0.500 [get_ports {rxd[*] rx_ctl}]
set_input_delay -clock virt_rx_clk -min -0.500 [get_ports {rxd[*] rx_ctl}]

# 下降沿发射的数据（必须加 -clock_fall 和 -add_delay！）
set_input_delay -clock virt_rx_clk -clock_fall -max  0.500 [get_ports {rxd[*] rx_ctl}] -add_delay
set_input_delay -clock virt_rx_clk -clock_fall -min -0.500 [get_ports {rxd[*] rx_ctl}] -add_delay

# 边沿对齐 + 90°移相：上升沿发的数据只由上升沿采，下降沿发的数据只由下降沿采
# 切掉“上升->下降”和“下降->上升”的虚假路径：
set_false_path -setup -rise_from [get_clocks virt_rx_clk] -fall_to [get_clocks rx_clk_90]
set_false_path -setup -fall_from [get_clocks virt_rx_clk] -rise_to [get_clocks rx_clk_90]
set_false_path -hold  -rise_from [get_clocks virt_rx_clk] -rise_to [get_clocks rx_clk_90]
set_false_path -hold  -fall_from [get_clocks virt_rx_clk] -fall_to [get_clocks rx_clk_90]
```

---

## 三、`set_output_delay` 彻底讲透（为什么 `-min` 几乎总是负数？）

### 物理路径模型

```text
          FPGA 内部 (Launch)               PCB 走线                 外部芯片 (Capture)
   +-----------------------+                                  +-------------------------+
   | FF -> [Logic] --> PIN |---[ T_data_pcb (min/max) ]------>| Ext FF (Tsu_ext/Th_ext) |
   |  ^                    |                                  |           ^             |
   +--|--------------------+                                  +-----------|-------------+
      | T_clk_fpga                                                        | T_clk_ext
      +--------------------- [板级晶振 / FPGA 随路输出时钟] ---------------+
```

### 通用公式（记住 `-min` 前面的负号！）

$$T_{\mathrm{out,max}} = T_{\mathrm{su,ext}} + T_{\mathrm{data,pcb,max}} - (T_{\mathrm{clk,ext,min}} - T_{\mathrm{clk,fpga,max}})$$

$$T_{\mathrm{out,min}} = -T_{\mathrm{h,ext}} + T_{\mathrm{data,pcb,min}} - (T_{\mathrm{clk,ext,max}} - T_{\mathrm{clk,fpga,min}})$$

**为什么 `-min` 是 $-T_{\text{h,ext}}$（负数）？**
- 外部芯片要求数据在时钟沿**之后**继续保持 $T_{\text{h,ext}}$ 不变。
- 在 STA 的 Hold 公式中：`Data_Arrival_Min >= Data_Required_Hold = -output_delay_min`。
- 只有把 `output_delay_min` 写成 **$-T_{\text{h,ext}}$**，代入公式才变成 `Data_Arrival_Min >= +T_h_ext`（即要求 FPGA 输出数据至少慢于 $T_{\text{h,ext}}$ 才能变化，保证不破坏外部芯片的保持时间）！
- **血泪教训**：如果你把正的 `T_h_ext`（比如 `+1.5`）填进 `-min`，工具会以为外部芯片需要 `-1.5 ns` 的保持时间，完全失去 Hold 保护！

#### 例题 2（系统同步输出）
100 MHz（10 ns）系统，外部芯片 $T_{\text{su,ext}} = 2.0\text{ ns}$，$T_{\text{h,ext}} = 1.0\text{ ns}$，PCB 走线 $T_{\text{data,pcb}} \in [0.4, 0.8]\text{ ns}$，时钟等长偏斜 $\pm 0.1\text{ ns}$：
- `max = 2.0 + 0.8 + 0.1 = +2.9 ns`
- `min = -1.0 + 0.4 - 0.1 = -0.7 ns`

```tcl
set_output_delay -clock virt_sys_clk -max  2.900 [get_ports {dout[*]}]
set_output_delay -clock virt_sys_clk -min -0.700 [get_ports {dout[*]}]
```

### 源同步输出（FPGA 同时输出随路时钟 `tx_clk` + `tx_data`）
必须先用 `create_generated_clock` 在 FPGA 输出时钟引脚上定义随路时钟，再把 `set_output_delay` 绑在这个随路时钟上：

```tcl
# 示例：FPGA 内部 PLL 输出 tx_clk_pll 经 ALTDDIO_OUT / ODDR 送到引脚 tx_clk
create_generated_clock -name tx_clk_out \
    -source [get_pins u_oddr/ck] \
    [get_ports tx_clk]

set_output_delay -clock tx_clk_out -max  2.000 [get_ports {tx_data[*]}]
set_output_delay -clock tx_clk_out -min -1.000 [get_ports {tx_data[*]}]
```

---

## 四、Altera Quartus (SDC) vs Xilinx Vivado (XDC) 实战对照

| 功能 | Altera / Intel Quartus (SDC + QSF) | Xilinx / AMD Vivado (XDC) |
|---|---|---|
| **自动推导 PLL 时钟** | `derive_pll_clocks`（**必写！**） | 工具自动推导，无需手动写 |
| **自动计算时钟抖动/不确定性** | `derive_clock_uncertainty`（**必写！**） | 工具自动计算，无需手动写 |
| **锁定输入/输出寄存器进 IO** | 在 `.qsf` 中写：<br>`set_instance_assignment -name FAST_INPUT_REGISTER ON -to din[*]`<br>`set_instance_assignment -name FAST_OUTPUT_REGISTER ON -to dout[*]` | 在 `.xdc` 中写：<br>`set_property IOB TRUE [get_ports {din[*] dout[*]}]` |
| **多路径延时叠加** | `-add_delay` | `-add_delay` |
| **异步时钟域最大数据延时** | `set_max_delay`（配合 `set_net_delay` 控制 skew） | `set_max_delay -datapath_only` |
| **切异步时钟组** | `set_clock_groups -asynchronous -group {...} -group {...}` | 同左 |
| **查看某引脚 Setup/Hold 报告** | TimeQuest:<br>`report_timing -setup -to [get_ports dout[*]] -detail full_path`<br>`report_timing -hold  -from [get_ports din[*]] -detail full_path` | Vivado:<br>`report_timing -setup -to [get_ports dout[*]]`<br>`report_timing -hold  -from [get_ports din[*]]` |

---

## 五、实战排错 Checklist（看到红色违例怎么办？）

1. **先看 `Launch Edge` 和 `Latch Edge` 对不对！**
   - 80% 的 I/O 违例不是板子跑不起来，而是约束把**边沿关系**写错了（例如半周期路径漏了 `-clock_fall`，或者 PLL 移相后需要 `set_multicycle_path` 调整 Launch/Latch 边沿）。
2. **检查是否把 I/O 寄存器锁进了 Fast I/O Register / IOB**：
   - 没锁进 IO 寄存器时，信号要从引脚绕一大圈进内核 Slice/ALM，每次重新编译延时都在飘；锁进 IO 寄存器后，路径延时固定且最小！
3. **Hold 违例（`Slack < 0` on Hold）排查顺序**：
   - ① 检查 `set_output_delay -min` 是不是忘了加负号！
   - ② 检查 DDR 接口是不是忘了切跨沿 `set_false_path`！
   - ③ 如果约束无误仍报 Hold 违例：
     - Altera Quartus：一般 Fitter 会自动插延时修 Hold；也可调 PLL 接收时钟相位，或调整 `INPUT_DELAY_CHAIN`。
     - Xilinx Vivado：调 MMCM/PLL 移相，或在输入端加 `IDELAYE2/IDELAYE3`。
4. **Setup 违例（`Slack < 0` on Setup）排查顺序**：
   - ① 确保输入进来**第一拍就打寄存器**（不要先过一堆组合逻辑再进 FF）；输出**直接由最后一级 FF 出引脚**。
   - ② 源同步接口通过 PLL 微调采样/发射时钟相位（把建立与保持余量调成对称，Setup Slack $\approx$ Hold Slack 就是最佳点！）。

---

## 六、可直接套用的工程模板

- Altera / Intel Quartus TimeQuest 模板：[templates/altera_quartus_io_template.sdc](templates/altera_quartus_io_template.sdc)
- Xilinx / AMD Vivado 模板：[templates/xilinx_vivado_io_template.xdc](templates/xilinx_vivado_io_template.xdc)
