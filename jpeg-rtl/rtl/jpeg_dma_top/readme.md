# jpeg_dma_top — 带 Avalon-MM DMA 与 HPS CSR 寄存器的完整 JPEG 加速器顶层

直接集成 `lib/dma`（`jpeg_dma_r.v` + `jpeg_dma_w.sv`）与完整 JPEG 4:2:2 核（`jpeg_422_core.sv`），支持 `ENABLE_RAW2YUV` 参数切换直通 YUV422 或 MIPI Packed RAW10/RAW12 拆包转 YUV422，对外提供标准的 Intel Platform Designer (Qsys) 接口：
- **Avalon-MM CSR Slave**（接 Cyclone V HPS Lightweight Bridge）+ `irq_o` 中断
- **Avalon-MM Burst Read Master**（接 DDR / FPGA2SDRAM 读 YCbCr 4:2:2 原图）
- **Avalon-MM Burst Write Master**（接 DDR / FPGA2SDRAM 写 `.jpg` 压缩结果）

## HPS 寄存器映射表（32-bit 字地址）

| 字节偏移 | 字地址 | 名称 | 读写 | 说明 |
| :---: | :---: | :--- | :---: | :--- |
| `0x00` | `0x0` | `CTRL` | R/W | `[0]=START`（写 1 启动一帧，自动清零）、`[1]=SOFT_RST`、`[2]=IRQ_EN`、`[4:3]=YUV_ORDER`（`0:YYUV, 1:YUYV, 2:UYVY, 3:YVYU`） |
| `0x04` | `0x1` | `STATUS` | R/W1C | `[0]=BUSY`（RO）、`[1]=DONE`（写 1 清零）、`[2]=RD_ERR`（写 1 清零） |
| `0x08` | `0x2` | `SRC_ADDR` | R/W | DDR 输入 YCbCr 4:2:2 基地址（4 字节对齐） |
| `0x0C` | `0x3` | `SRC_LEN` | R/W | 输入帧总字节数（默认 `W × H × 2`） |
| `0x10` | `0x4` | `DST_ADDR` | R/W | DDR 输出 JPEG 基地址（4 字节对齐） |
| `0x14` | `0x5` | `BURST_CFG` | R/W | `[3:0]=RD_BURST`（默认 8）、`[11:8]=WR_BURST`（默认 8） |
| `0x18` | `0x6` | `IMG_INFO` | RO | `{ MAX_HEIGHT[15:0], MAX_WIDTH[15:0] }`（硬件编译期最大分辨率） |
| `0x1C` | `0x7` | `JPEG_BYTES` | RO | 压缩后的精确 `.jpg` 字节数（不含末尾 burst 对齐填充） |
| `0x20` | `0x8` | `CYCLE_CNT` | RO | 本帧压缩耗时（时钟周期数） |
| `0x24` | `0x9` | `VERSION` | RO | `32'h4A50_0100` |
| `0x28` | `0xA` | `IMG_SIZE` | R/W | `{ ACT_HEIGHT[15:0], ACT_WIDTH[15:0] }`（运行时实际分辨率，须 $\le$ 最大值且宽为 16 倍数、高为 8 倍数，复位默认等于最大值） |

## 仿真运行

```powershell
vsim -c -do rtl/jpeg_dma_top/sim.tcl
```

> **综合提示**：`sim_scfifo.sv`、`avalon_mm_ddr_sim.sv`、`tb_jpeg_dma_top.sv` 仅用于 QuestaSim 独立仿真，导入 Quartus 工程综合时请排除这 3 个文件（Quartus 会自动使用原生 `scfifo` IP）。
