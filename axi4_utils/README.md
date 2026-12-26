# AXI4 总线关键拼图 (`axi4_utils`)

面向 FPGA 片上互联与自定义 DMA/外设子系统的 AXI4 / AXI4-Lite 基础设施模块，复用仓库内的 `reg_slice` 与 `async_fifo_fwft`。

## 模块列表

| 文件 | 模块 | 功能说明 |
|---|---|---|
| `rtl/axi4_reg_slice.sv` | `axi4_reg_slice` | AXI4 五通道全带宽打拍器（支持逐通道 bypass，双向切断组合路径） |
| `rtl/axi4_lite_reg_slice.sv` | `axi4_lite_reg_slice` | AXI4-Lite 五通道全带宽打拍器 |
| `rtl/axi4_burst_splitter.sv` | `axi4_burst_splitter` | AXI4 突发拆分器：自动遵守 **4KB 边界** 与 `MAX_BURST_LEN`，重生成 `wlast`、合并 `bresp`、屏蔽中间 `rlast` |
| `rtl/axi4_lite_interconnect.sv` | `axi4_lite_interconnect` | 参数化 `1-to-N` AXI4-Lite 地址译码互联，未命中地址自动回复 `DECERR (2'b11)` 防止总线挂死 |
| `rtl/axi4_to_axi4_lite.sv` | `axi4_to_axi4_lite` | AXI4-Full（支持多拍 Burst）→ AXI4-Lite 协议转换桥 |
| `rtl/axi4_async_bridge.sv` | `axi4_async_bridge` | AXI4 五通道异步跨时钟域桥（基于 `async_fifo_fwft`） |

## 仿真

```tcl
cd axi4_utils
do sim.tcl
```
