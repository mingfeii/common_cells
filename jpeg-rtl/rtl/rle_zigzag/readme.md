# rle_zigzag — Zig-Zag 重排 + DPCM + RLE + VLI 编码模块

对应项目 `README.md` 第五章：接收第四章 [quantizer.sv](../quantizer/quantizer.sv) 输出的 12-bit 量化系数，完成 **Zig-Zag 之字形重排 → 分量独立 DC 差分（DPCM）→ AC 游程编码（RLE，含 `ZRL` 与 `EOB`）→ 变长整数编码（VLI `Size / Amplitude`）**，输出标准化 Token 流直接送往第六章霍夫曼查表。

## 模块结构

- `zigzag_buf.sv`：双 Bank `64 × 12-bit`（1.5 Kbit）乒乓缓存，按 `in_raster_idx_i` 写入并按标准 `ZIGZAG_IDX[0..63]` 读出，顺手吸收前级按列输出顺序。
- `dpcm_rle_vli.sv`：两状态机（`ST_SCAN` / `ST_EMIT_ZRL`）：
  - Y / Cb / Cr 各自独立维护 `prev_dc`，每帧 `in_sof_i` 自动清零；
  - 严格延迟发送 `ZRL (15, 0)`，确保末尾连续 0 全部收敛为单个 `EOB (0, 0)`，且 `zz[63]` 非零时不发 `EOB`。
- `rle_zigzag_top.sv`：顶层封装。

## 仿真运行

在项目根目录或 `rtl/rle_zigzag` 目录下执行：

```powershell
vsim -c -do rtl/rle_zigzag/sim.tcl
```
