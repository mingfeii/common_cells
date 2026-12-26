# JPEG 后端（第 6～7 章）与整机联调详解

本文档详细讲解 JPEG 编码器最后两章——**第 6 章霍夫曼编码（`rtl/huffman/`）**、**第 7 章变长比特打包与 JFIF 封装（`rtl/bit_packer/`）**以及**整机顶层（`rtl/jpeg_top/`）**的核心原理与 RTL 实现细节。

---

## 1. 全链路总览（`jpeg_422_core.sv`）

```mermaid
flowchart LR
    IN["Ch.1 raw2yuv_top<br/>{y0, y1, cb, cr}<br/>32-bit 4:2:2"] --> MCU["Ch.2 mcu_packer_422<br/>8 行乒乓 + (-128)"]
    MCU --> DCT["Ch.3 dct_2d_top<br/>行 DCT + 转置 + 列 DCT"]
    DCT --> Q["Ch.4 quantizer<br/>Q16 倒数乘 + 对称舍入"]
    Q --> RLE["Ch.5 rle_zigzag_top<br/>Zig-Zag + DPCM + RLE/VLI"]
    RLE --> HUFF["Ch.6 huffman_encoder<br/>Annex K ROM 查表<br/>拼 27-bit 变长字"]
    HUFF --> PACK["Ch.7a bit_packer<br/>64-bit 移位拼接<br/>0xFF00 填充 + 帧尾补 1"]
    PACK --> JFIF["Ch.7b jfif_framer<br/>623B 头 + 码流 + FFD9"]
    JFIF --> OUT["标准 .jpg 字节流<br/>8-bit valid/ready"]
```

---

## 2. 第六章：霍夫曼编码（`huffman_encoder.sv` + `huffman_rom_pkg.sv`）

对应文件：
- [huffman_encoder.sv](file:///f:/work/prj/jpeg_process/rtl/huffman/huffman_encoder.sv)
- [huffman_rom_pkg.sv](file:///f:/work/prj/jpeg_process/rtl/huffman/huffman_rom_pkg.sv)

### 2.1 输入是什么？输出是什么？
- **输入（来自第 5 章 `rle_zigzag_top`）**：每个 Token 包含 `is_dc`、`comp_id`（0=Y, 1=Cb, 2=Cr）、`run[3:0]`、`size[3:0]` 和 `amp[10:0]`。
- **输出（送给第 7 章 `bit_packer`）**：一个**已经把 `[霍夫曼码字 + VLI 幅值码]` 拼好的单一变长比特字**：
  - `out_bits_o [26:0]`（右对齐，高位补 0）
  - `out_bit_len_o [4:0]`（有效比特数，`1 ~ 27`）

### 2.2 为什么 ROM 每项是 21-bit？
JPEG 标准（ITU-T T.81 Annex K）中：
- 霍夫曼码字最长为 **16 bit**（`code[15:0]`）；
- 码长范围是 **`1 ~ 16`**，**必须用 5 bit（`bit_len[4:0]`）** 存储（如果误用 4 bit，长度 16 会截断成 0！）；
- 所以每条 ROM 表项采用 `{ code[15:0], bit_len[4:0] }` = **21 bit**：
  - DC 亮度/色度表各只有 12 项（直接综合为极小 LUT）；
  - AC 亮度/色度表各 256 项，以 `{ run[3:0], size[3:0] }` 直接作为 8-bit 地址查表（仅占 1~2 个 M10K/BRAM）。

### 2.3 两级流水线怎么拼 `[霍夫曼码字 + 幅值码]`？
- **Stage 1**：按 `in_is_dc_i` 和 `in_comp_id_i` 同步查出 16-bit `s1_huff_code` 和 5-bit `s1_huff_len`，同时打拍保存 `s1_amp` 和 `s1_amp_len (= in_size_i)`。
- **Stage 2**：一行移位合并完成拼接：
  ```systemverilog
  combined_bits = ( { 11'd0, s1_huff_code } << s1_amp_len ) | { 16'd0, s1_amp };
  combined_len  = s1_huff_len + { 1'b0, s1_amp_len };
  ```
  - 举例：若霍夫曼码是 `3'b010`（长 3），幅值 `amp` 是 `2'b11`（长 2），左移 2 位再或上 `amp` → `5'b01011`（总长 5）。
  - 对于 `EOB (0,0)`、`ZRL (15,0)` 或 `DC diff = 0`，`s1_amp_len == 0`、`s1_amp == 0`，公式自动退化为直接输出霍夫曼码字本身，**无需特殊分支**。

---

## 3. 第七章（上）：变长比特拼接与 `0xFF00` 字节填充（`bit_packer.sv`）

对应文件：[bit_packer.sv](file:///f:/work/prj/jpeg_process/rtl/bit_packer/bit_packer.sv)

这是整个 JPEG 编码器里**最容易在边界条件上出错的模块**。本设计用 4 条清晰优先级规则把所有边界一网打尽：

### 3.1 64-bit 右对齐移位缓冲
- `bit_buf [63:0]` 的低 `bit_cnt` 位（`bit_buf[bit_cnt - 1 : 0]`）存放所有尚未凑满整字节的待输出比特，**高位先进先出（MSB First）**。
- 只有在 `bit_cnt < 8` 时才拉高 `in_ready_o` 吃进下一拍（最多 27 bit），因此 `bit_cnt` 最大只有 `7 + 27 = 34 ≤ 64`，绝对不会溢出。

### 3.2 四级优先级状态逻辑（按从高到低执行）

| 优先级 | 触发条件 | 硬件动作 | 解决的问题 |
| :---: | :--- | :--- | :--- |
| **1** | `stuff_zero == 1` | 输出 `8'h00`，清零 `stuff_zero`；若此时 `eof_pending && bit_cnt == 0`，打上 `out_eof_o = 1` | **JPEG 字节填充**：凡是码流吐出 `0xFF`，下一拍必须强行插 `0x00` 防止解码器误判成 Marker |
| **2** | `bit_cnt >= 8` | 取出最高 8 位 `top_byte = bit_buf >> (bit_cnt - 8)` 输出，`bit_cnt -= 8`；若 `top_byte == 0xFF` 则置位 `stuff_zero`（且推迟 `out_eof_o` 到 `0x00` 发出后！） | 逐字节吐出码流，同时用 `rem_mask` 清掉已吐出的高位，保持 `bit_buf` 波形干净 |
| **3** | `eof_pending && bit_cnt > 0` | 在低位补 `pad_len = 8 - bit_cnt` 个 **`1`**，令 `bit_cnt = 8` | **帧尾字节对齐**：JPEG 规定最后不足 1 字节必须补 `1`；下一拍回到优先级 2 吐出，**若补 `1` 后恰好凑成 `0xFF`，还会自动触发优先级 1 补 `0x00`！** |
| **4** | `in_fire`（`bit_cnt < 8`） | `bit_buf <= (bit_buf << in_bit_len_i) \| in_bits_i`，`bit_cnt += in_bit_len_i`；记录 `sof_pending` / `eof_pending` | 压入新的变长比特字 |

---

## 4. 第七章（下）：JFIF 文件头尾封装（`jfif_framer.sv` + `jfif_hdr_pkg.sv`）

对应文件：
- [jfif_framer.sv](file:///f:/work/prj/jpeg_process/rtl/bit_packer/jfif_framer.sv)
- [jfif_hdr_pkg.sv](file:///f:/work/prj/jpeg_process/rtl/bit_packer/jfif_hdr_pkg.sv)

标准 Baseline 4:2:2 JFIF 文件头固定为 **623 字节**，包含：`SOI (FFD8)` → `APP0` → `DQT0 (亮度)` → `DQT1 (色度)` → `SOF0` → `DHT (DC0/AC0/DC1/AC1)` → `SOS`。

- **动态分辨率注入**：`jfif_framer` 根据模块参数 `IMG_HEIGHT` 和 `IMG_WIDTH`，在发到 `SOF0` 对应的第 `163~166` 字节时，自动用大端 16-bit 宽高覆盖 ROM 模板，**换任意分辨率（64×64、1280×960、2592×1944）无需重新生成 ROM**。
- **5 状态极简状态机**：
  1. `ST_IDLE`：检测到 `bit_packer` 第一拍有效（`in_valid_i`）时立刻启动，先吐 `0xFF`（`out_sof_o = 1`）并进入 `ST_HEADER`；
  2. `ST_HEADER`：反压暂停 `bit_packer`（`in_ready_o = 0`），连续吐完 623 字节文件头；
  3. `ST_BODY`：1:1 透传 `bit_packer` 压缩字节流，直到收到 `in_eof_i`；
  4. `ST_EOI_FF` → `ST_EOI_D9`：依次补发文件尾 **`0xFF 0xD9`**（最后一个字节拉高 `out_eof_o = 1`），回到 `ST_IDLE` 迎接下一帧。

---

## 5. 端到端闭环仿真验证

在项目根目录运行：

```powershell
vsim -c -do rtl/jpeg_top/sim.tcl
```

[tb_jpeg_e2e.sv](file:///f:/work/prj/jpeg_process/rtl/jpeg_top/tb_jpeg_e2e.sv) 会自动完成：
1. 读取 Python 参考模型生成的 `64×64` YCbCr 4:2:2 像素流；
2. 连续跑 **2 帧**（第 1 帧全速并导出 `rtl/jpeg_top/golden_64/rtl_out.jpg`；第 2 帧加随机输入空泡 + 下游重度反压，不复位连续跑）；
3. 与 Python 参考模型生成的 `ref_out.jpg` 进行 **逐字节比对（918 / 918 字节 0 差异通过）**。
