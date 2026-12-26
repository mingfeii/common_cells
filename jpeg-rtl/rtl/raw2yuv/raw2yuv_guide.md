# RAW 转 YCbCr 4:2:2（`raw2yuv`）算法原理与 RTL 实现详解

本文档详细讲解 JPEG 压缩项目第一章 `rtl/raw2yuv` 模块的**图像算法原理**、**关键工程细节**以及 **FPGA RTL 硬件实现架构**，帮助你把每一行代码和背后的数学/硬件逻辑彻底对应起来。

---

## 1. 整体定位与数据流架构

在 FPGA JPEG 压缩链路中，`raw2yuv` 负责把摄像头 Sensor 输出的单色 **Bayer RAW** 像素流，转换为可直接送入第二章（`16×8` MCU 分块 + `-128` 电平偏移）的 **YCbCr 4:2:2 宏像素流**。

```mermaid
flowchart LR
    IN["Bayer RAW 流<br/>10-bit 单色<br/>1 像素/拍"] --> LB["1. bayer_line_buffer<br/>双行 BRAM + 3×3 滑窗<br/>边界镜像 + 自动冲刷"]
    LB --> DM["2. bayer_demosaic<br/>双线性去马赛克<br/>+ 截位至 8-bit RGB"]
    DM --> CSC["3. rgb2ycbcr<br/>BT.601 Full-Range<br/>Q10 定点 3×3 矩阵"]
    CSC --> SUB["4. yuv444_to_422<br/>水平 2-tap 色度均值<br/>打包 2 像素/拍"]
    SUB --> OUT["YCbCr 4:2:2 流<br/>{y0, y1, cb, cr}<br/>32-bit 宏像素"]
```

全链路统一采用 **`valid / ready` 握手机制**，支持上游任意空泡（`in_valid_i = 0`）和下游任意反压（`out_ready_i = 0`），不会丢像素、也不会错位。

---

## 2. 第一级：3×3 滑窗与双行缓存（`bayer_line_buffer.sv`）

### 2.1 为什么要做 3×3 滑窗与边界镜像？

Bayer RAW 图像每个像素点只记录 R、G、B 中的一种分量。以最常见的 **RGGB** 阵列为例：

```text
列:    0   1   2   3
行 0:  R   G   R   G   ...
行 1:  G   B   G   B   ...
行 2:  R   G   R   G   ...
行 3:  G   B   G   B   ...
```

要想恢复某个中心像素缺失的另外两种颜色，必须同时拿到它周围的 **3×3 邻域**（上一行、当前行、下一行，共 3 行 × 3 列 = 9 个像素）。

#### 关键细节：为什么边界必须用“镜像”而不能用“重复/补零”？

假设我们在左上角 `(0, 0)`（它是 `R` 像素）：
- 它的右邻 `(0, 1)` 是 `G`，下邻 `(1, 0)` 是 `G`，右下角 `(1, 1)` 是 `B`。
- 如果像普通灰度图那样把第 0 行**复制**到第 -1 行，那 `R` 的上邻就会变成 `R` 而不是 `G`——**拜耳色相被破坏**，插值出来的 G 分量会混入 R，导致图像四条边出现明显的**彩边/伪色**！
- 如果采用**跨边界对称镜像**：
  - 上边界 `y = -1` 镜像到 `y = 1`
  - 下边界 `y = H` 镜像到 `y = H - 2`
  - 左边界 `x = -1` 镜像到 `x = 1`
  - 右边界 `x = W` 镜像到 `x = W - 2`

以 `(0, 0)` 为例，镜像后 3×3 窗口变为：

```text
原始邻域（越界）           镜像后（色相 100% 保持）
  ?    ?    ?               (1,1)B   (1,0)G   (1,1)B
  ?  (0,0)R (0,1)G   --->   (0,1)G   (0,0)R   (0,1)G
  ?  (1,0)G (1,1)B          (1,1)B   (1,0)G   (1,1)B
```

上下左右全是 `G`，四个对角全是 `B`，**所有四条边和四个角的拜耳色相都严格保持不变**，而且输出图像分辨率严格等于 `IMG_WIDTH × IMG_HEIGHT`（例如 `1280 × 960`），完美满足后续 JPEG 要求宽高为 `16×8` 倍数的约束。

---

### 2.2 RTL 是怎么实现零冲突双行 BRAM 和自动冲刷的？

对应代码：[bayer_line_buffer.sv](file:///f:/work/prj/jpeg_process/rtl/raw2yuv/bayer_line_buffer.sv)

#### (1) 两块 Simple Dual-Port BRAM 的“错拍读写”

3×3 窗口需要 3 行像素：当前输入行 `row2`（直接来自 `in_raw_i`）、上一行 `row1`（存在 `lb0_mem`）、上两行 `row0`（存在 `lb1_mem`）。

如果同一拍对同一地址 `x` 又读又写，不同 FPGA（Intel M10K / Xilinx BRAM）的 Read-First / Write-First 行为可能不一致。本模块采用**错拍写回（Stage 0 读、Stage 1 写）**彻底规避冲突：

```text
时钟周期 T (Stage 0, 处理列 x):
  读 lb0_mem[x] -> 下一拍得到 lb0_rdata = 像素(y-1, x)
  读 lb1_mem[x] -> 下一拍得到 lb1_rdata = 像素(y-2, x)
  寄存 in_raw_i -> 下一拍得到 s1_raw    = 像素(y,   x)

时钟周期 T+1 (Stage 1, 写回列 x，同时 Stage 0 在读列 x+1):
  写 lb0_mem[x] <= s1_raw    (把当前行存入 lb0，供下一行用)
  写 lb1_mem[x] <= lb0_rdata (把刚才读出的上一行挪入 lb1，供下两行用)
```

- 写地址是 `s1_x`（列 `x`），读地址是 `s0_x`（列 `x+1`），**读写地址永远不同**，任何 FPGA 都能 100% 综合成最干净的 Simple Dual-Port BRAM。

#### (2) 3×3 移位寄存器与“多走 1 列 + 多走 1 行”的自动冲刷

中心像素 `(center_y, center_x)` 相对当前输入像素 `(s0_y, s0_x)` 滞后 **1 行 + 1 列**。如果上游连续不停地发像素（没有任何行消隐/帧消隐），最后 1 列和最后 1 行怎么吐出来？

模块通过扩展坐标计数范围，非常优雅地自动完成冲刷：
- **第 0 行 (`s0_y == 0`)**：只把 `s0_x = 0 .. W-1` 写入 `lb0_mem`，不产生输出。
- **第 `1 .. H-1` 行**：`s0_x` 计数到 `0 .. W`（共 `W + 1` 拍）：
  - `s0_x = 0 .. W-1`：接收输入像素（`in_ready_o = 1`），更新 BRAM 并移入 3×3 滑窗；从 `s0_x >= 1` 起输出 `center_x = s0_x - 1`。
  - `s0_x = W`（**EOL 冲刷拍**）：`need_input = 0`，拉低 `in_ready_o` 暂停上游 1 拍，不写 BRAM，往滑窗右侧移入 1 列占位数据，此时 `center_x = W - 1` 刚好滑到窗口正中央，再由水平镜像用左侧列替换右侧占位列，输出本行最后一个像素！
- **第 `H` 行（**EOF 冲刷行**）**：`is_eof_flush_row = 1`，全程拉低 `in_ready_o`，不再吃新帧数据，而是从 `lb0_mem / lb1_mem` 读出第 `H-1` 和 `H-2` 行，配合垂直镜像自动吐出整帧最后一行（`center_y = H - 1`），最后一拍打上 `out_eof_o = 1`，随后 `s0_x, s0_y` 归零迎接下一帧。

#### (3) 全局流水线反压

整条滑窗流水线由单一使能信号 `pipe_ready = !out_valid_o || out_ready_i` 统一门控：
- 只要下游 `out_ready_i = 0` 且输出寄存器已有数据，BRAM 读、BRAM 写、坐标计数器、3×3 移位寄存器、输出寄存器**同步冻结**，恢复后无缝续传。

---

## 3. 第二级：双线性去马赛克（`bayer_demosaic.sv`）

### 3.1 算法原理：4 种中心像素的双线性插值

拿到 3×3 镜像窗口 `p00 ~ p22`（中心为 `p11`）后，根据中心像素本身的颜色，插值公式分为 4 种情况：

```text
窗口编号:
  p00  p01  p02
  p10  p11  p12
  p20  p21  p22
```

| 中心颜色（Phase） | R 分量 | G 分量 | B 分量 |
| :--- | :--- | :--- | :--- |
| `2'b00`（中心是 **R**） | `p11` | `(p01 + p21 + p10 + p12 + 2) >> 2`（十字 4 邻平均） | `(p00 + p02 + p20 + p22 + 2) >> 2`（对角 4 邻平均） |
| `2'b01`（中心是 **R 行的 G**） | `(p10 + p12 + 1) >> 1`（左右 2 邻平均） | `p11` | `(p01 + p21 + 1) >> 1`（上下 2 邻平均） |
| `2'b10`（中心是 **B 行的 G**） | `(p01 + p21 + 1) >> 1`（上下 2 邻平均） | `p11` | `(p10 + p12 + 1) >> 1`（左右 2 邻平均） |
| `2'b11`（中心是 **B**） | `(p00 + p02 + p20 + p22 + 2) >> 2`（对角 4 邻平均） | `(p01 + p21 + p10 + p12 + 2) >> 2`（十字 4 邻平均） | `p11` |

> **细节 1（四舍五入与防溢出）**：除以 2 加 `1` 再右移 1 位，除以 4 加 `2` 再右移 2 位；如果像素全是最大值（如 10-bit `1023`），`(1023 + 1023 + 1) >> 1 = 1023`，但为保险起见 RTL 中对最高进位做了饱和钳位。
>
> **细节 2（支持所有 4 种 Bayer 阵列）**：只需一行异或即可同时兼容 RGGB / GRBG / GBRG / BGGR：
> ```systemverilog
> s1_phase <= { in_y_lsb_i, in_x_lsb_i } ^ BAYER_PATTERN;
> ```
> 其中 `BAYER_PATTERN` 为 `2'b00=RGGB`, `2'b01=GRBG`, `2'b10=GBRG`, `2'b11=BGGR`。

### 3.2 位宽映射（10/12-bit RAW → 8-bit RGB）

JPEG Baseline 标准要求每个通道为 **8-bit（`0 ~ 255`）**。去马赛克先在原始 `RAW_WIDTH`（如 10-bit）精度下做完插值，保留最高精度，最后再取高 8 位 `[RAW_WIDTH - 1 : RAW_WIDTH - 8]` 输出 `r_o, g_o, b_o`。

### 3.3 RTL 流水线结构（2 拍延迟）

对应代码：[bayer_demosaic.sv](file:///f:/work/prj/jpeg_process/rtl/raw2yuv/bayer_demosaic.sv)

- **Stage 1**：并行计算 4 个方向邻域和：水平和 `s1_sum_h`、垂直和 `s1_sum_v`、十字和 `s1_sum_cross`、对角和 `s1_sum_diag`，同时锁存中心点 `s1_center` 和 `s1_phase`。
- **Stage 2**：加舍入偏置并右移，根据 `s1_phase` 四选一 MUX 选出 `r_full, g_full, b_full`，截高 8 位寄存输出。
- 拆成 2 级流水后，每级只有很短的加法器或 MUX，时序极好，可轻松跑 200+ MHz。

---

## 4. 第三级：RGB 到 YCbCr 色彩空间转换（`rgb2ycbcr.sv`）

### 4.1 关键坑点：JPEG 必须是 Full-Range BT.601！

视频接口（如 HDMI / SDI / BT.656）常用 **Limited Range**（Y 在 `16~235`，Cb/Cr 在 `16~240`），但 **JPEG / JFIF 标准明确规定使用 Full-Range ITU-R BT.601（Y/Cb/Cr 全部为 `0 ~ 255`）**：

$$
\begin{aligned}
Y  &=  0.299 \cdot R + 0.587 \cdot G + 0.114 \cdot B \\
Cb &= -0.168736 \cdot R - 0.331264 \cdot G + 0.500 \cdot B + 128 \\
Cr &=  0.500 \cdot R - 0.418688 \cdot G - 0.081312 \cdot B + 128
\end{aligned}
$$

如果误用了 Limited Range 公式，压缩出来的 `.jpg` 会发灰、对比度偏低。

### 4.2 定点量化设计（Q10 系数与“零色偏”特性）

FPGA 不做浮点，将所有系数放大 $2^{10} = 1024$ 倍并取整，同时把 `+0.5` 四舍五入偏置（`+512`）和色度 `+128` 偏置（`128 << 10 = 131072`）合并成一个常数 `131584`：

$$
\begin{aligned}
Y  &= (\; 306 \cdot R + 601 \cdot G + 117 \cdot B +    512) \gg 10 \\
Cb &= (-173 \cdot R - 339 \cdot G + 512 \cdot B + 131584) \gg 10 \\
Cr &= (\; 512 \cdot R - 429 \cdot G -  83 \cdot B + 131584) \gg 10
\end{aligned}
$$

注意这组 Q10 系数有一个非常讲究的数学性质——**每一行的系数和都精确守恒**：
- Y 行：`306 + 601 + 117 = 1024` → 纯白 `(255, 255, 255)` 精确等于 `Y = 255`
- Cb 行：`-173 - 339 + 512 = 0` → 任意纯灰 `R = G = B` 精确等于 `Cb = 128`（**零色偏**）
- Cr 行：`512 - 429 - 83 = 0` → 任意纯灰 `R = G = B` 精确等于 `Cr = 128`（**零色偏**）

### 4.3 RTL 流水线结构（3 拍延迟）

对应代码：[rgb2ycbcr.sv](file:///f:/work/prj/jpeg_process/rtl/raw2yuv/rgb2ycbcr.sv)

- **Stage 1（乘法级）**：把 8-bit 无符号 `r_i, g_i, b_i` 高位补 `1'b0` 扩展成 9-bit 有符号数，与 11-bit 有符号系数做 9 路并行乘法（DSP 友好）。
- **Stage 2（累加级）**：3 路乘积相加并加上舍入/色度偏置常数，得到 21-bit 有符号和 `s2_y_sum / s2_cb_sum / s2_cr_sum`。
- **Stage 3（移位与饱和级）**：直接切片 `[20 : 10]` 完成算术右移 10 位，再经 `clamp_u8` 饱和钳位至 `[0, 255]` 后寄存输出。

---

## 5. 第四级：4:4:4 到 4:2:2 色度下采样与打包（`yuv444_to_422.sv`）

### 5.1 算法原理：为什么用均值滤波而不是直接丢弃？

JPEG 4:2:2 要求水平方向每 2 个相邻像素 `(偶像素, 奇像素)` 共享 1 组 `(Cb, Cr)`：
- **直接隔点丢弃（Decimation）**：直接丢掉奇像素的色度，在彩色锐利边缘容易出现**锯齿和色度混叠（Aliasing）**。
- **2-tap 水平均值滤波（本模块采用）**：
  $$
  Y_0 = Y_{\text{even}}, \quad Y_1 = Y_{\text{odd}}, \quad Cb = \frac{Cb_{\text{even}} + Cb_{\text{odd}} + 1}{2}, \quad Cr = \frac{Cr_{\text{even}} + Cr_{\text{odd}} + 1}{2}
  $$
  只多用 2 个 8-bit 加法器，就能显著抑制色度混叠，同时保持与标准图像库一致的滤波质量。

### 5.2 为什么输出打包成 `{y0, y1, cb, cr}`（2 像素/拍）？

在第二章（JPEG 4:2:2 MCU 分块）中，1 个 MCU 对应 `16×8` 像素区域（2 个 Y 块 + 1 个 Cb 块 + 1 个 Cr 块）：
- 每拍输出 1 个完整的 4:2:2 宏像素 `{y0_o, y1_o, cb_o, cr_o}`，意味着：
  - 1 行 1280 像素 = 640 拍；
  - 1 个 `16×8` MCU 区域 = **8 拍宽 × 8 行高**；
  - 下一级直接把 `y0, y1` 写进 Y 缓存、`cb` 写进 Cb 缓存、`cr` 写进 Cr 缓存，**不需要再做奇偶拍解复用**，接口最清爽。

### 5.3 RTL 奇偶配对与反压细节

对应代码：[yuv444_to_422.sv](file:///f:/work/prj/jpeg_process/rtl/raw2yuv/yuv444_to_422.sv)

- 用 `odd_pixel` 状态位区分当前输入是偶像素（`0`）还是奇像素（`1`）：
  - **偶像素拍**：锁存 `even_sof / even_y / even_cb / even_cr`，`odd_pixel <= 1`，不拉高输出。
  - **奇像素拍**：把当前奇像素与锁存的偶像素合并计算 `(even_cb + cb_i + 1) >> 1`，同时透传 `even_sof` 作为本拍 `out_sof_o`、当前奇像素的 `in_eol_i / in_eof_i` 作为 `out_eol_o / out_eof_o`，拉高 `out_valid_o` 并把 `odd_pixel` 清零。
- **握手条件**：
  ```systemverilog
  assign in_ready_o = !odd_pixel || !out_valid_o || out_ready_i;
  ```
  - 偶像素只要存进内部暂存器即可（哪怕此时输出端正被反压，也能先吃进 1 个偶像素），奇像素则必须等输出端空闲或正在被下游取走时才接收，彻底避免吞吐冒泡。

---

## 6. 顶层性能与 FPGA 资源估算（以 `1280×960`, 10-bit RAW 为例）

对应代码：[raw2yuv_top.sv](file:///f:/work/prj/jpeg_process/rtl/raw2yuv/raw2yuv_top.sv)

| 指标 | 数值 / 估算 | 说明 |
| :--- | :--- | :--- |
| **总流水延迟** | **1 行 + 8 拍** | 行缓存约 1 行 + 2 拍，Demosaic 2 拍，RGB2YCbCr 3 拍，4:2:2 奇偶配对 1 拍 |
| **稳态吞吐率** | **1 输入像素 / 拍**<br>（输出 1 宏像素 / 2 拍） | 除每行末 1 拍 EOL 冲刷与帧末 1 行 EOF 冲刷外，无任何气泡 |
| **BRAM / M10K** | **2 × (1280 × 10 bit) ≈ 25.6 Kbit** | Intel Cyclone V 约占 **3 个 M10K**；Xilinx 7 系列约占 **1 个 36Kb BRAM** |
| **DSP 乘法器** | **7 ~ 9 个**（9×11-bit） | `COEFF_CBB = 512` 和 `COEFF_CRR = 512` 综合器会自动优化成左移 9 位，实际仅需 **7 个小乘法器** |
| **仿真验证** | [tb_raw2yuv.sv](file:///f:/work/prj/jpeg_process/rtl/raw2yuv/tb_raw2yuv.sv) + [sim.tcl](file:///f:/work/prj/jpeg_process/rtl/raw2yuv/sim.tcl) | 3 帧自检（彩条 / 渐变+输入空泡 / 随机图+双向反压），逐拍 bit-accurate 0 误差通过 |
