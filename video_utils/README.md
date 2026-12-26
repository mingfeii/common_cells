# 视频时序、测试图与流桥接 (`video_utils`)

面向 FPGA 视频显示（HDMI / MIPI / LVDS）与图像采集链路的常用视频基础模块，复用 `async_fifo_fwft` 实现跨时钟域无损桥接。

## 模块列表

| 文件 | 模块 | 功能说明 |
|---|---|---|
| `rtl/video_timing_gen.sv` | `video_timing_gen` | 运行时可配视频时序发生器（HSYNC / VSYNC / DE / SOF / EOL / 像素坐标 / 帧计数） |
| `rtl/video_tpg.sv` | `video_tpg` | AXI4-Stream 视频测试图发生器（彩条、水平/垂直渐变、棋盘格、动态斜向彩条、纯色） |
| `rtl/video_native_to_axis.sv` | `video_native_to_axis` | Native Video (`HS/VS/DE/DATA`) → AXI4-Stream Video (`tuser=SOF, tlast=EOL`) 异步时钟桥 |
| `rtl/video_axis_to_native.sv` | `video_axis_to_native` | AXI4-Stream Video → Native Video 异步时钟桥（SOF 帧同步锁定 + VTG 消隐预填充） |

## 仿真

`tb_video_utils` 构建了 **100 MHz TPG → 74 MHz Native Video → 125 MHz AXI-Stream** 的三异步时钟域完整回环测试：

```tcl
cd video_utils
do sim.tcl
```
