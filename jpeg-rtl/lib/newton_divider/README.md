# Newton-Raphson Pipeline Divider

## 实现思路

`newton_division` 是一个全流水有符号定点整数除法器。它将除数归一化到 `[1, 2)`，由 64 项常量 LUT 获取倒数初值，再执行两次 Newton-Raphson 迭代：

```
x[n+1] = x[n] * (2 - D * x[n])
```

最后将被除数与倒数相乘，并依据前导零计数反归一化。

## 结构

- **Stage 1**：符号处理、除零检测、CLZ、除数归一化、64 项 Q0.18 倒数 LUT。
- **Stage 2-3**：第一次 Newton-Raphson 迭代。
- **Stage 4-5**：第二次 Newton-Raphson 迭代。
- **Stage 6**：被除数与倒数相乘。
- **Stage 7**：反归一化、符号恢复、寄存输出。

输入 `valid_i` 到输出 `valid_o` 的延迟是 **6 个时钟周期**，吞吐率为每周期一个输入。

## 接口

```systemverilog
newton_division #(
  .N(46),
  .M(30)
) u_div (
  .clk_i,
  .rst_n_i,
  .dividend_i,
  .divisor_i,
  .valid_i,
  .quotient_o,
  .valid_o,
  .div_by_zero_o
);
```

- `dividend_i`：`N` 位有符号被除数。
- `divisor_i`：`M` 位有符号除数。
- `quotient_o`：`N` 位有符号商，采用截断语义。
- `div_by_zero_o`：与 `valid_o` 对齐。除数为 0 时该位为 1，`quotient_o` 输出 0。

## 定点与精度

- 内部倒数使用 Q0.24。
- LUT 使用 6 位地址、Q0.18 常量，再扩展到 Q0.24。
- 两次牛顿迭代将 LUT 初值误差平方两次。
- 对 `N=46`、`M=30` 的验证输入，商相对 SystemVerilog `/` 截断结果的最大绝对误差为 1 LSB。

## 验证

运行：

```sh
iverilog -g2012 -o /tmp/newton_tb.vvp \
  newton_clz.sv newton_recip_lut.sv newton_division.sv tb_newton_division.sv
vvp /tmp/newton_tb.vvp
```

testbench 覆盖：

- 正/负被除数和除数；
- 除数为 0；
- D2C 风格的定点输入；
- 500 组连续、每周期一组的随机输入；
- 输出顺序、`valid_o` 和 `div_by_zero_o` 对齐；
- 与 SystemVerilog `/` 参考模型的商误差统计。
