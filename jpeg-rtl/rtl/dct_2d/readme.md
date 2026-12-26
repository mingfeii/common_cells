# dct_2d — 可分离 8×8 2D-DCT 变换模块

对应项目 `README.md` 第三章：接收第二章 [mcu_packer_422.sv](../mcu_packer/mcu_packer_422.sv) 输出的 8-bit 有符号 `8×8` 块流（`-128 ~ +127`），经 **行 1D-DCT → 64×16 乒乓转置 RAM → 列 1D-DCT** 流水线，输出 12-bit 有符号 2D-DCT 频域系数 `F(u, v)`，与 [jpeg_ref_model.py](../../sim/jpeg_ref_model.py) **逐比特 0 误差对齐**。

## 核心特点

- **奇偶蝶形对称分解（`dct_1d.sv`）**：利用 Q3.13 余弦矩阵的精确奇偶对称性，每路 1D-DCT 仅需 **4 个并行 DSP 乘法器**（整个 2D-DCT 共 **8 个 DSP**），吞吐保持满速 **1 样点/拍**。
- **双 Bank 乒乓转置缓存（`dct_transpose_buf.sv`）**：`2 × 64 × 16-bit = 2 Kbit`，按行写、将 6-bit 地址高低 3 位互换按列读，零冲突完成转置。
- **省掉第二次转置**：`dct_2d_top` 直接输出 `out_u_o`、`out_v_o` 和光栅索引 `out_raster_idx_o = { out_u_o, out_v_o }`，第四章量化 ROM 和第五章 Zig-Zag RAM 直接按此索引寻址即可。

## 仿真运行

在项目根目录或 `rtl/dct_2d` 目录下执行：

```powershell
vsim -c -do rtl/dct_2d/sim.tcl
```
