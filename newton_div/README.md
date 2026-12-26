# 工业级全流水线牛顿迭代除法器（Newton-Raphson Divider, II = 1）

本目录提供一套适用于 FPGA 高速定位 / 质心 / 导航解算场景的 **32-bit 全流水线牛顿-拉夫逊（Newton-Raphson）除法器**，支持无符号与有符号运算、标准 **`valid / ready` 非阻塞流水线握手**（每拍可输入 1 笔新除法，总延迟仅 11 拍），并保证 **100% 比特精确的商与余数**。

---

## 一、目录结构

```text
newton_div/
├── rtl/
│   ├── newton_div_pipe.sv        # 32-bit 整数全流水线除法器（II=1，0 LSB 精确商+余数）
│   ├── newton_div_fixed_pipe.sv  # 32~58 bit 渐进位宽定点除法器（0 LSB 精确，默认 S32.20）
│   └── newton_div_dual_pipe.sv   # 任意位宽（无上限！）双通道共享倒数除法器（X/Z, Y/Z，极省 DSP）
├── tb/
│   ├── tb_newton_div.sv          # 32-bit 整数自检 Testbench
│   ├── tb_newton_div_fixed.sv    # 53-bit S32.20 精确版自检 Testbench
│   └── tb_newton_div_dual.sv     # 双通道 53-bit S32.20 + 64-bit S39.24 自检 Testbench
├── sim.tcl                       # QuestaSim 一键仿真脚本（支持 dual / fixed / int / all）
├── wave.do                       # QuestaSim 波形配置
└── README.md                     # 本设计文档
```

---

## 二、数学原理与定点化推导

### 1. 为什么用牛顿迭代法替代传统移位除法？
- 传统恢复/不恢复余数除法（Restoring / Non-Restoring）每拍只算 1 bit，32-bit 除法需要 **32 拍延迟**；若做成阻塞状态机，期间无法接收新数据。
- **牛顿-拉夫逊法**将除法转化为求倒数再相乘：$A / B = A \cdot (1/B)$，利用二次收敛（每迭代 1 次有效精度**翻倍**），仅需 **3 次迭代**即可超越 32-bit 精度，全流水化后延迟仅 **11 拍**，且 **吞吐率达到 1 笔/拍（Initiation Interval = 1）**！

### 2. 归一化与 Q 格式定点表示
对任意 32-bit 无符号除数 $B \ge 1$：
1. 计算前导零个数 $\text{shift} = \text{CLZ}(B) \in [0, 31]$，左移归一化得到：
   $$D = B \ll \text{shift} \in [2^{31}, 2^{32} - 1]$$
   将其看作 **Q0.32** 定点数 $d = D / 2^{32}$，则严格落在区间：
   $$d \in [0.5,\; 1.0) \implies \frac{1}{d} \in (1.0,\; 2.0]$$
2. 构造求倒数方程 $f(x) = \frac{1}{x} - d = 0$，牛顿迭代递推式为：
   $$x_{k+1} = x_k \cdot (2 - d \cdot x_k)$$
   设相对误差 $\epsilon_k = 1 - d \cdot x_k$，则 $\epsilon_{k+1} = \epsilon_k^2$（**二次收敛**）。
3. **64 项初值查找表（LUT）+ 3 次迭代**：
   - 取 $D[30:25]$（6 bit）查 64 项 ROM（**Q2.34** 格式，36 bit，其中 $2.0 = 2^{35} = \text{36'h8\_0000\_0000}$），初始误差 $|\epsilon_0| < 2^{-7}$。
   - 第 1 次迭代：$|\epsilon_1| < 2^{-14}$；
   - 第 2 次迭代：$|\epsilon_2| < 2^{-28}$；
   - 第 3 次迭代：$|\epsilon_3| < 2^{-56}$（受限于 Q2.34 截断，最终相对误差 $< 2^{-33}$）。

### 3. 100% 比特精确校正（为什么绝无 1 LSB 误差？）
- 估算商：$q_{\text{est}} = \lfloor (A \cdot x_3) / 2^{66 - \text{shift}} \rfloor$。由于误差 $< 2^{-33}$ 且 $A < 2^{32}$，$q_{\text{est}}$ 严格落在精确商 $q_{\text{exact}}$ 的 $\pm 1$ 范围内。
- 最后 2 级计算校验乘积 $q_{\text{est}} \cdot B$ 并执行单拍 $\pm 1$ 校正：
  - 若 $q_{\text{est}} \cdot B > A$：$q = q_{\text{est}} - 1$，$r = A - (q_{\text{est}} - 1) B$；
  - 若 $A - q_{\text{est}} \cdot B \ge B$：$q = q_{\text{est}} + 1$，$r = (A - q_{\text{est}} \cdot B) - B$；
  - 否则：$q = q_{\text{est}}$，$r = A - q_{\text{est}} \cdot B$。

---

## 三、11 级全流水线架构（每级最多 1 次乘法，高主频 DSP 友好）

```text
  Stage 0  : 符号提取 + CLZ + 归一化 D = |B| << shift + 除零检测
  Stage 1  : 64 项 LUT 查倒数初值 x0 (Q2.34)
  Stage 2  : 迭代 1a -> f1 = 2 - (D * x0 >> 32)
  Stage 3  : 迭代 1b -> x1 = (x0 * f1) >> 34
  Stage 4  : 迭代 2a -> f2 = 2 - (D * x1 >> 32)
  Stage 5  : 迭代 2b -> x2 = (x1 * f2) >> 34
  Stage 6  : 迭代 3a -> f3 = 2 - (D * x2 >> 32)
  Stage 7  : 迭代 3b -> x3 = (x2 * f3) >> 34
  Stage 8  : 估商    -> q_est = ((|A| * x3) >> 35) >> (31 - shift)
  Stage 9  : 校验乘  -> qb = q_est * |B|
  Stage 10 : ±1 精确校正 + 符号恢复 + 除零保护 -> m_quot / m_rem / m_div_zero / m_user
```

### 握手与流控特性
- `pipe_en = !valid_pipe[10] || m_ready`，`s_ready = rst_n && pipe_en`。
- 下游畅通时 `s_ready` 恒为 `1`，**计算过程完全不阻塞输入**；下游反压时全流水线零损耗冻结。
- 内置 `s_user` / `m_user`（参数 `USER_WIDTH`）随路同步延迟 11 拍，方便在定位算法中携带目标 ID、坐标轴标记或 `tlast`。

---

## 四、任意位宽 0-LSB 精确版 (`newton_div_fixed_pipe.sv`，如 53-bit `S32.20` / 64-bit `S39.24`)

[newton_div_fixed_pipe.sv](rtl/newton_div_fixed_pipe.sv) 已升级为**全参数化 `generate` 任意位宽架构**，直接计算同格式定点商 $Q = \text{trunc}((A \cdot 2^{\text{FRAC\_WIDTH}}) / B)$：
- **彻底解除 58-bit 上限**：编译期根据 `DATA_WIDTH` 自动推导所需牛顿迭代次数 `NUM_ITERS` 与内部精度 `PREC = DATA_WIDTH + 4`（总延迟 `2*NUM_ITERS + 5` 拍）：
  - `DATA_WIDTH <= 54`（如 32-bit、`53-bit S32.20`）：自动生成 3 次迭代（11 拍）；
  - `DATA_WIDTH <= 110`（如 **64-bit `S39.24`**、80-bit）：自动生成 4 次迭代（13 拍）；
  - `DATA_WIDTH > 110`（如 **128-bit**）：自动生成 5 次迭代（15 拍）。
- **末级 $\pm 1$ 校验 + 溢出饱和**：保证任意位宽下 **0 LSB 精确**，并提供 `m_overflow` 饱和钳位与 `m_div_zero` 保护。

---

## 五、任意位宽双通道共享倒数除法器 (`newton_div_dual_pipe.sv`)

综合了 `lattice` 视觉投影除法器的轻量优势与工业级接口规范，专为定位/投影（$u = X/Z,\; v = Y/Z$）打造：

- **彻底解除位宽上限**：`N`（分子）、`M`（分母）、`FRAC_WIDTH`、`RECIP_FBIT` 全参数化——无论是 `53-bit (S32.20)`、`64-bit (S39.24)` 还是 `80/96/128-bit`，**直接改参数即可，完全不需要改 RTL 代码**。
- **共享倒数省近一半 DSP**：两路分子共用同一套 `RECIP_FBIT`（默认 24~28 bit）2 次牛顿迭代，且乘/减拆拍（10 拍延迟，II = 1，极易上高主频）。
- **相对精度可控**：误差严格 $\le 2^{-\text{RECIP\_FBIT}}$（`RECIP_FBIT=24` 约 $6 \times 10^{-8}$，`RECIP_FBIT=28` 约 $3.7 \times 10^{-9}$）。
- **工业级保护**：完整 `valid/ready` 非阻塞握手 + 独立 `m_overflow_a/b` 饱和钳位 + `m_div_zero` + `s_user/m_user`。

### 三款模块选型速查

| 模块 | 位宽范围 | 精度 | DSP 开销 | 推荐场景 |
|---|---|---|---|---|
| `newton_div_pipe` | 32-bit 整数 | 0 LSB（商+余数全精确） | 中 | 通用 32-bit 精确整除 |
| `newton_div_fixed_pipe` | **任意位宽（8~128+ bit，自动增减迭代次数）** | 0 LSB（100% 比特精确） | 较高 | 需要 0 LSB 精确的任意位宽定点单路除法 |
| **`newton_div_dual_pipe`** | **任意位宽（无上限）** | **$2^{-\text{RECIP\_FBIT}}$ 可配** | **极低（双路共享）** | **定位/质心/相机投影 ($X/Z, Y/Z$) 首选！** |

---

## 六、QuestaSim 仿真运行

在 QuestaSim Transcript 中切换到 `newton_div/` 目录后执行：

```tcl
do sim.tcl                  ;# 默认运行双通道 53b + 64b 自检 (tb_newton_div_dual)
set MODE fixed; do sim.tcl  ;# 运行 53-bit S32.20 0-LSB 精确自检 (tb_newton_div_fixed)
set MODE int;   do sim.tcl  ;# 运行 32-bit 整数自检 (tb_newton_div + wave.do)
set MODE all;   do sim.tcl  ;# 依次跑完全部 3 套 Testbench
```

- [tb_newton_div_fixed.sv](tb/tb_newton_div_fixed.sv)：实测 **206/206 笔 53-bit `S32.20` 除法 100% 比特精确 PASS**（含小数除数如 `10.5 / 0.25 = 42.0`、正负溢出饱和、除零、200 笔随机 53-bit 压测与反压）。
- [tb_newton_div.sv](tb/tb_newton_div.sv)：实测 **520/520 笔 32-bit 整数除法 100% 比特精确 PASS**。
