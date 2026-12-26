# raw2yuv — Bayer RAW 转 YCbCr 4:2:2 预处理模块

对应项目 `README.md` 第一章：将 Sensor 输出的 Bayer RAW 图像流转换为可供后续第二章（JPEG 4:2:2 MCU `16x8` 分块）直接处理的 **YCbCr 4:2:2** 宏像素流。

> 详细算法原理、工程细节与逐级 RTL 实现解析请阅读：[raw2yuv_guide.md](./raw2yuv_guide.md)

## 数据流架构

```text
Bayer RAW (RAW_WIDTH bit)
  │
  ▼
[1] bayer_line_buffer.sv   2 行 BRAM 行缓存 + 3x3 滑窗 + 边界镜像 + EOL/EOF 自动冲刷
  │
  ▼
[2] bayer_demosaic.sv      双线性插值去马赛克 (支持 RGGB/GRBG/GBRG/BGGR) + 高位截位至 8-bit RGB
  │
  ▼
[3] rgb2ycbcr.sv           ITU-R BT.601 Full-Range (JFIF 0~255) Q10 定点转换 -> YCbCr 4:4:4
  │
  ▼
[4] yuv444_to_422.sv       水平相邻 2 像素色度均值滤波下采样 -> YCbCr 4:2:2 宏像素流
  │
  ▼
{ y0_o, y1_o, cb_o, cr_o } (每拍输出 2 个水平像素，直接对接 16x8 MCU 分块)
```

## 文件说明

| 文件 | 说明 |
| :--- | :--- |
| `raw2yuv_top.sv` | 顶层模块，例化并串联 4 级流水线，支持 `IMG_WIDTH`、`IMG_HEIGHT`、`RAW_WIDTH`、`BAYER_PATTERN` 参数化配置 |
| `bayer_line_buffer.sv` | 双行 BRAM 缓存与 3x3 滑窗，边界采用保持拜耳色相的镜像延拓，输出分辨率与输入严格一致 |
| `bayer_demosaic.sv` | 2 级流水双线性插值，将单色 Bayer 恢复为 8-bit `R/G/B` |
| `rgb2ycbcr.sv` | 3 级流水 Q10 定点矩阵乘加，严格遵循 JPEG Full-Range BT.601 公式，灰度无色偏 |
| `yuv444_to_422.sv` | 水平 2 像素配对，Cb/Cr 采用 `(c0 + c1 + 1) >> 1` 均值下采样，输出 `{y0, y1, cb, cr}` |
| `tb_raw2yuv.sv` | 自检仿真平台，内置逐拍比对参考模型，覆盖彩条、渐变、随机图像及反压/空泡测试 |
| `sim.tcl` | QuestaSim 一键编译与仿真脚本 |

## 仿真运行

在 `rtl/raw2yuv` 目录下执行：

```powershell
vsim -c -do sim.tcl
```
