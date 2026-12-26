# 定点定位数学核设计原理（0-DSP 全流水 CORDIC & 精确开方器）

本目录与 [../newton_div](../newton_div) 共同构成面向定位、导航与坐标解算的 **全流水线（II = 1）`valid / ready` 数学库**。两个模块均做到 **0 DSP 消耗**（纯移位加减）、**每拍吞吐 1 笔**且支持下游无损反压。

---

## 一、目录结构

```text
dsp_math/
├── rtl/
│   ├── cordic_pipe.sv  # 14 级 0-DSP 全流水 CORDIC（Rotation: sin/cos；Vectoring: atan2/mag）
│   └── sqrt_pipe.sv    # 0-DSP 全流水精确恢复余数开方器（任意偶数位宽，默认 32-bit）
├── tb/
│   └── tb_dsp_math.sv  # 自检 Testbench（全 4 象限 sin/cos、atan2 + 154 笔精确开方）
├── sim.tcl             # QuestaSim 一键仿真脚本
└── README.md           # 本设计文档
```

---

## 二、CORDIC (`cordic_pipe.sv`) 设计原理

### 1. 为什么 CORDIC 不用乘法器就能算三角函数和 `atan2`？
二维平面上向量 $(x, y)$ 逆时针旋转角度 $\theta$ 的经典公式为：

$$\begin{bmatrix} x' \\ y' \end{bmatrix} = \cos\theta \begin{bmatrix} 1 & -\tan\theta \\ \tan\theta & 1 \end{bmatrix} \begin{bmatrix} x \\ y \end{bmatrix}$$

CORDIC 的核心思想是把任意目标角度拆成一系列**固定微旋转角** $\alpha_i = \arctan(2^{-i})$（$i = 0, 1, \dots, N-1$）的累加，使得 $\tan\alpha_i = 2^{-i}$——于是矩阵乘法彻底退化为**算术右移 `>>> i` 和加减法**：

$$x_{i+1} = x_i - d_i \cdot (y_i \gg i), \qquad y_{i+1} = y_i + d_i \cdot (x_i \gg i), \qquad z_{i+1} = z_i - d_i \cdot \alpha_i$$

其中方向 $d_i \in \{+1, -1\}$：
- **Rotation 旋转模式（`MODE = 0`，求 $\cos\theta, \sin\theta$）**：目标把残余角 $z \to 0$，即 $z_i \ge 0$ 时取 $d_i = +1$，否则 $d_i = -1$。
- **Vectoring 向量模式（`MODE = 1`，求 $\operatorname{atan2}(y, x)$ 与模长）**：目标把 $y \to 0$，即 $y_i < 0$ 时取 $d_i = +1$，否则 $d_i = -1$。

### 2. 固有增益 $K$ 与预补偿
每次微旋转去掉了因子 $\cos\alpha_i = 1 / \sqrt{1 + 2^{-2i}}$，经过 14 级迭代后向量模长会被放大固定倍数：

$$K = \prod_{i=0}^{13} \sqrt{1 + 2^{-2i}} \approx 1.646760258$$

- 在 **Rotation 模式**下，我们在初始输入直接令 $x_0 = 16384 / K = 9949$（Q1.14 格式中 `1.0 = 16384`），经过 14 级放大后输出端自然得到**无增益误差的真实 $\cos\theta$ 和 $\sin\theta$**，全程 **0 乘法器**！
- 在 **Vectoring 模式**下，输出模长 `m_x` 为 $K \cdot \sqrt{x^2 + y^2}$，角度 `m_angle` 则不受 $K$ 影响。

### 3. 全四象限预折叠（Quadrant Pre-Folding）
标准 CORDIC 的收敛域只有 $[-99.7^\circ, +99.7^\circ]$（即 $[-\pi/2, +\pi/2]$）。为了让模块直接支持全圆周 $[-\pi, +\pi)$，Stage 0 加入了零开销的象限预旋转：
- **Rotation 模式**：利用 16-bit 有符号相位的高两位 `s_angle[15:14]` 判象限（`01` 为 $(+\pi/2, +\pi)$，`10` 为 $(-\pi, -\pi/2)$），预先旋转 $\mp 90^\circ$（只需交换并取反 $x_0, y_0$）。
- **Vectoring 模式**：当 $x < 0$（第 2、3 象限）时，预先旋转 $\mp 90^\circ$ 折叠到右半平面 $x \ge 0$，并将初始角 $z_0$ 设为 $\pm 16384$（$\pm \pi/2$）。

### 4. 内部位宽保护
虽然输入输出为 16-bit，内部 `x_p`、`y_p` 扩展为 **20-bit 有符号数**，留出 4 bit 高位余量防止 1.65 倍增益溢出。

---

## 三、全流水精确开方器 (`sqrt_pipe.sv`) 设计原理

### 1. 逐位恢复余数算法（Digit-by-Digit Restoring Square Root）
对任意 $2W$-bit 无符号整数 $X$ 求 $W$-bit 精确平方根 $Q = \lfloor\sqrt{X}\rfloor$：
- 将 $X$ 从高位到低位**每 2 bit 分成一组**（共 $W$ 组，每级流水处理 1 组、产出 1 bit 商）。
- 设当前已求出的高部分商为 $q$，当前余数为 $r$。拉入下一组 2 bit 后构成新余数 $r' = 4r + b_{\mathrm{pair}}$。
- 要判断下一位商能否取 `1`，只需检验 $(2q + 1)^2 - (2q)^2 = 4q + 1$：
  - 若 $r' \ge (4q + 1)$（硬件上就是拼接 `{cur_root, 2'b01}` 做一次无符号比较！）：该位商取 `1`，余数更新为 $r' - (4q + 1)$；
  - 否则：该位商取 `0`，余数保持 $r'$。

### 2. 硬件与定点优势
- **0 DSP**：每级只有 1 个移位拼接 + 1 个比较器 + 1 个减法器，延迟 = `DATA_WIDTH / 2` 拍（32-bit 为 16 拍），吞吐率 **1 笔/拍（II = 1）**。
- **100% 比特精确**：严格满足 $Q^2 + R = X$ 且 $0 \le R \le 2Q$。
- **天然支持定点数**：若输入是 `U(2I).(2F)`（例如 Q16.16 的 32-bit 定点数），输出 `m_root` 直接就是 `U(I).(F)`（Q8.8 的 16-bit 定点数），无需任何移位换算！

---

## 四、QuestaSim 仿真运行

在 QuestaSim Transcript 进入 `dsp_math/` 执行：

```tcl
do sim.tcl
```

[tb_dsp_math.sv](tb/tb_dsp_math.sv) 自动验证全 4 象限 `sin/cos`、全 4 象限 `atan2`、以及 154 笔 32-bit 精确开方与周期性下游反压。
