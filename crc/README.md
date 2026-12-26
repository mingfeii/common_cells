# 参数化并行 CRC 引擎设计原理 (`crc/`)

[crc_parallel.sv](rtl/crc_parallel.sv) 是一套支持任意数据位宽（8 / 16 / 32 / 64 bit）、任意 CRC 位宽与多项式的通用并行 CRC 发生/校验器，采用标准 `valid / ready / last` 包流接口，单拍即可吞吐一个宽字。

---

## 一、目录结构

```text
crc/
├── rtl/
│   └── crc_parallel.sv  # 通用并行 CRC 引擎（支持 IEEE CRC-32 / CRC-16-CCITT 等）
├── tb/
│   └── tb_crc.sv        # 国际标准向量自检 Testbench ("123456789")
├── sim.tcl              # QuestaSim 一键仿真脚本
└── README.md            # 本设计文档
```

---

## 二、核心设计原理

### 1. 从串行 LFSR 到单拍并行异或树
传统串行 CRC 每拍处理 1 bit：

$$c_{\mathrm{next}} = (c \ll 1) \oplus (\mathrm{fb} \cdot \mathrm{POLY}), \qquad \mathrm{fb} = c_{W-1} \oplus d_{\mathrm{in}}$$

如果接口是 32-bit（如以太网 GMII/AXI-Stream）或 64-bit，串行方式需要 32~64 拍才能处理一拍数据，根本跟不上吞吐。

**并行 CRC 的核心原理**：因为异或（$\oplus$）满足线性叠加律，把串行递推循环在组合逻辑 `function` 中直接展开 `DATA_WIDTH` 次，综合工具会自动将其化简为一棵**纯 LUT 组合异或树（通常仅 2~4 级 LUT）**，实现 **1 拍处理整个宽字**，且对不同 `POLY` 和 `DATA_WIDTH` 零人工推导错误！

### 2. 完整兼容 Rocksoft CRC 五要素模型
不同协议对 CRC 的字节序与位序要求差异极大，本模块完整参数化了标准五要素：
- **`POLY`**：生成多项式（省略最高次项 $x^W$，如 IEEE CRC-32 为 `32'h04C11DB7`）。
- **`INIT`**：每包开始时的初值（如 `32'hFFFFFFFF`）。
- **`REF_IN`**：输入每字节是否按位反转（LSB-first 送入 LFSR，以太网/USB 为 `1`，CCITT-FALSE 为 `0`）。
- **`REF_OUT`**：最终结果是否整体按位反转。
- **`XOR_OUT`**：最终输出异或掩码（如以太网 CRC-32 取反 `32'hFFFFFFFF`）。

### 3. 多字节顺序与零气泡连续包
- 当 `DATA_WIDTH > 8`（如 32-bit）时，严格按 **LSB 字节优先**（`s_data[7:0]` -> `s_data[15:8]` -> ...）顺序馈入，与 AXI4-Stream 字节序完全一致。
- 当 `s_valid && s_ready && s_last` 触发时，当拍输出最终 `m_crc` 与 1 拍 `m_crc_valid`，同时在同一时钟沿将 `crc_reg <= INIT`，**下一拍立刻可以无缝进入下一包，零气泡**。

---

## 三、常用协议参数速查

| 标准协议 | `CRC_WIDTH` | `POLY` | `INIT` | `XOR_OUT` | `REF_IN` | `REF_OUT` | `"123456789"` 标准值 |
|---|---|---|---|---|---|---|---|
| **IEEE 802.3 Ethernet CRC-32** | `32` | `32'h04C11DB7` | `32'hFFFFFFFF` | `32'hFFFFFFFF` | `1` | `1` | **`32'hCBF43926`** |
| **CRC-16 / CCITT-FALSE** | `16` | `16'h1021` | `16'hFFFF` | `16'h0000` | `0` | `0` | **`16'h29B1`** |
| **CRC-16 / MODBUS** | `16` | `16'h8005` | `16'hFFFF` | `16'h0000` | `1` | `1` | **`16'h4B37`** |
| **CRC-8 / SMBus** | `8` | `8'h07` | `8'h00` | `8'h00` | `0` | `0` | **`8'hF4`** |

---

## 四、QuestaSim 仿真运行

在 QuestaSim Transcript 进入 `crc/` 执行 `do sim.tcl`，自动校验标准 `"123456789"` 的 IEEE CRC-32 (`0xCBF43926`)、CRC-16/CCITT-FALSE (`0x29B1`) 以及 32-bit 并行与 8-bit 串行逐字节一致性。
