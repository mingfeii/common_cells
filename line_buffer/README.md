# 通用行缓存与 NxN 滑窗 (`line_buffer`)

面向 FPGA 图像处理 / ISP 流水线的通用 BRAM 行缓存与 2D 滑窗模块，支持任意奇数核尺寸（3x3、5x5、7x7...）、三种边界填充策略以及完整的 `valid/ready` 反压。

## 模块列表

| 文件 | 模块 | 功能说明 |
|---|---|---|
| `rtl/line_buffer.sv` | `line_buffer` | 参数化 `NUM_LINES` 行缓存，使用 `NUM_LINES - 1` 块同步读 BRAM（无同地址读写冲突），输出垂直对齐的一列像素 |
| `rtl/sliding_window.sv` | `sliding_window` | 参数化 `N x N` 2D 滑窗生成器，自动完成行尾/帧尾刷新（输出与输入严格同尺寸 `W x H`），支持 3 种边界填充 |

## 边界填充模式 (`BORDER_MODE`)

- `0` (`ZERO`)：越界像素补 `0`
- `1` (`REPLICATE`)：边缘像素复制钳位（`aaaa|abcd|dddd`）
- `2` (`MIRROR`)：镜像反射（`dcb|abcd|cba`）

## 仿真

```tcl
cd line_buffer
do sim.tcl
```
