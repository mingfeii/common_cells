# 板级常用 I/O 套件设计原理 (`misc_io/`)

本目录整理了 FPGA 板级调试、外触发控制、激光/电机驱动与脉冲测距中最常重复编写的 3 个基础工业模块。

---

## 一、目录结构

```text
misc_io/
├── rtl/
│   ├── debounce.sv       # 外部引脚 2-FF 同步 + 消抖 + 单拍边沿脉冲
│   ├── pwm_gen.sv        # 周期边界影子寄存器无毛刺 PWM 生成器
│   └── pulse_measure.sv  # 2-FF 同步 + 逐周期高电平脉宽与总周期测量
├── tb/
│   └── tb_misc_io.sv     # 自检 Testbench（消抖滤除毛刺 + PWM 到脉宽测量闭环）
├── sim.tcl               # QuestaSim 一键仿真脚本
└── README.md             # 本设计文档
```

---

## 二、各模块设计原理

### 1. 外部引脚消抖器 (`debounce.sv`)
机械按键、光耦隔离输入或长线外触发信号在跳变瞬间往往伴随几微秒到几毫秒的抖动毛刺，且相对 FPGA 时钟完全异步：
- **两级 `(* ASYNC_REG = "TRUE" *)` 同步器**：先消除跨时钟域亚稳态。
- **连续稳定计数器**：只有当同步后的信号 `s2` **连续 `DEBOUNCE_CYCLES` 拍**保持与当前输出 `dout` 不同时，才更新 `dout`；中途哪怕出现 1 拍回弹毛刺，计数器立即清零重新计时。
- **单拍边沿脉冲**：在 `dout` 翻转的同一拍输出 1 周期的 `rise_pulse` 或 `fall_pulse`，可直接触发下游状态机。

### 2. 无毛刺影子缓冲 PWM 生成器 (`pwm_gen.sv`)
初学者写 PWM 常直接拿计数器 `cnt` 与动态配置端口 `cfg_duty` 比较，一旦软件在周期中途把 `cfg_duty` 从大改小（例如从 80% 改到 20%，而此时 `cnt` 正好在 50%），输出会立刻产生**半截窄脉冲毛刺（Runt Pulse）**，在激光调制或电机 H 桥驱动中非常危险。

本模块的工业级做法：
- **周期边界影子寄存器（Shadow Buffering）**：内部运行始终只与 `period_shadow` / `duty_shadow` 比较；只有当一个完整周期结束（`cnt >= period_shadow - 1`）时，才统一锁存新的 `cfg_period` 和 `cfg_duty`，确保每一次周期/占空比切换都绝对平滑无毛刺。
- 同时在每周期末尾输出 1 拍 `period_pulse`，便于与 ADC 采样或外触发同步。

### 3. 脉宽与周期精确测量器 (`pulse_measure.sv`)
适用于外触发频率检测、编码器测速、超声波/激光回波脉宽测距：
- **2-FF 同步 + 上升沿检测**：安全捕获外部异步信号边沿。
- **`armed` 首次丢弃机制**：复位刚释放时信号可能正处于半个周期中间；通过 `armed` 标志自动丢弃第一个不完整周期，从第二个上升沿起，每到来一个上升沿就输出 1 拍 `meas_valid`，同时锁存上一个完整周期的精确 `high_cycles`（高电平拍数）与 `period_cycles`（总周期拍数）。

---

## 三、QuestaSim 仿真运行

在 QuestaSim Transcript 进入 `misc_io/` 执行 `do sim.tcl`，自动验证消抖器的 4 拍毛刺滤除与稳定边沿检测，以及 `pwm_gen -> pulse_measure` 闭环下动态修改周期/占空比后的精确测量。
