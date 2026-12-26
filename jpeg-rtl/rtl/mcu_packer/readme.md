# mcu_packer — YCbCr 4:2:2 MCU 分块与电平偏移模块

对应项目 `README.md` 第二章：将第一章 [raw2yuv_top.sv](../raw2yuv/raw2yuv_top.sv) 输出的光栅扫描 YCbCr 4:2:2 宏像素流 `{y0, y1, cb, cr}` 缓存为 **8 行乒乓条带**，按标准 JPEG 4:2:2 MCU 顺序（`Y0 → Y1 → Cb → Cr` 四个 `8×8` 块）读出，并通过最高位取反无损完成 `-128` 电平偏移（`0 ~ 255` → `-128 ~ +127`），直接送入第三章 2D-DCT。

## 核心特点

- **双 Bank 乒乓 BRAM 缓存**：`bank0_mem` / `bank1_mem` 严格单口读写分离（写 Bank 0 时读 Bank 1，反之亦然），零读写冲突。
- **全 `valid / ready` 双向流控**：无论上游速率快还是下游反压停顿，通过 `bank_full[1:0]` 自动协调，不丢像素、不溢出。
- **零加法器 `-128` 电平偏移**：输出级直接 `{ ~sel_byte[7], sel_byte[6:0] }` 完成无符号到有符号转换。
- **完整块级控制信号**：附带 `out_comp_id_o`（`0=Y, 1=Cb, 2=Cr`）、`out_blk_idx_o`（`0..63`）、`out_blk_first_o`、`out_blk_last_o`、`out_sof_o`、`out_eof_o`，方便直接透传给 DCT、量化与 DPCM/霍夫曼。

## 仿真运行

在项目根目录或 `rtl/mcu_packer` 目录下执行：

```powershell
vsim -c -do rtl/mcu_packer/sim.tcl
```
