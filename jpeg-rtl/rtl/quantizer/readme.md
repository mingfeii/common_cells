# quantizer — 定点 JPEG 量化模块（乘法 + 移位替代除法）

对应项目 `README.md` 第四章：直接接收第三章 [dct_2d_top.sv](../dct_2d/dct_2d_top.sv) 输出的 12-bit 有符号频域系数 `F(u, v)`，通过预存 Q16 量化倒数 ROM（`M = round(65536 / Q)`）完成正负对称四舍五入量化，输出 12-bit 量化系数送往第五章（Zig-Zag / DPCM / RLE）。

## 核心特点

- **乘法替代除法**：`|F| × M + 32768 >> 16` 后恢复符号，仅需 **1 个 DSP 乘法器**。
- **内置标准 ITU-T T.81 亮度/色度 Q 表**：按 `in_comp_id_i` 自动切换亮度表（`0..63`）与色度表（`64..127`），并直接用 `in_raster_idx_i` 寻址，无缝兼容 `dct_2d_top` 的按列输出顺序。
- **3 级流水 + 全局反压**：满速 1 样点/拍，与 [jpeg_ref_model.py](../../sim/jpeg_ref_model.py) 逐比特 0 误差对齐。

## 仿真运行

在项目根目录或 `rtl/quantizer` 目录下执行：

```powershell
vsim -c -do rtl/quantizer/sim.tcl
```
