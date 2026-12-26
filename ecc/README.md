# ECC 检错纠错 (`ecc` — SECDED Extended Hamming)

参数化 **SECDED（纠 1 位错、检 2 位错）扩展汉明码** 编解码器与 ECC-BRAM 封装模块，支持任意数据位宽（8/16/32/64/128 bit 等），自动推导校验位宽。

## 模块列表

| 文件 | 模块 | 功能说明 |
|---|---|---|
| `rtl/ecc_secded_enc.sv` | `ecc_secded_enc` | 参数化 SECDED 编码器，系统码输出 `{overall_parity, hamming_parity, data}`，可选 `PIPE_REG` |
| `rtl/ecc_secded_dec.sv` | `ecc_secded_dec` | 参数化 SECDED 译码纠错器，自动纠 1 位错并上报 `err_single` / `err_double` / `syndrome` |
| `rtl/ecc_secded_ram.sv` | `ecc_secded_ram` | 带 ECC 保护的简单双口 BRAM 封装，内置单/双比特错误计数器与写路径故障注入接口 |

## 常见位宽开销

| `DATA_WIDTH` | `HAMM_BITS` | `ECC_WIDTH` | `CODE_WIDTH` |
|---:|---:|---:|---:|
| 8 | 4 | 5 | 13 |
| 16 | 5 | 6 | 22 |
| 32 | 6 | 7 | 39 |
| 64 | 7 | 8 | 72 |
| 128 | 8 | 9 | 137 |

## 仿真

`tb_ecc_secded` 对 8/32/64-bit 进行了全比特位单比特纠错与**全部 2-bit 错误组合**穷举验证，并测试了 `ecc_secded_ram` 故障注入与错误计数：

```tcl
cd ecc
do sim.tcl
```
