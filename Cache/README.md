# FPGA Cache 硬件设计实战教程（Direct-Mapped & 2-Way Set-Associative + LRU）

本目录原本只有教材《计算机组成与设计》§5.12 的教学代码片段（`dm_cache_fsm.sv`），存在组合读 RAM 无法映射 BRAM、锁存器推断、未对齐写回地址、无软复位清空 Tag 等问题。

现已重构为一套**真正可综合、可映射 FPGA BRAM、带黄金参考自检仿真**的完整 Cache 教程，同时提供 **直接映射（1-Way Direct-Mapped）** 与 **二路组相联（2-Way Set-Associative + LRU）** 两套同接口 RTL 供对比学习。

---

## 一、目录结构

```text
Cache/
├── rtl/
│   ├── dm_cache.sv         # 工业级 BRAM 友好 直接映射 Cache（Write-Back / Write-Allocate）
│   └── set_assoc_cache.sv  # 工业级 BRAM 友好 2 路组相联 Cache（True 1-bit LRU 替换）
├── tb/
│   └── tb_cache.sv         # 黄金参考自检 Testbench（同台对比 1-Way vs 2-Way 命中率）
├── sim.tcl                 # QuestaSim 一键仿真脚本
├── wave.do                 # QuestaSim 分组波形配置
└── README.md               # 本教程文档
```

> 注：原目录中的教材文件（`dm_cache_fsm.sv` / `Section-5-12_Advanced.pdf` 等）暂保留作为历史对照，新工程请直接使用 `rtl/` 下的模块。

---

## 二、Cache 核心原理：地址划分与 3C Miss

### 1. 32 位地址如何拆解？

假设每个 Cache Line（缓存行）大小为 **16 字节（4 个 32-bit 字 = 128 bit）**，总容量 **1 KB**：

- **直接映射（1-Way，`INDEX_BITS = 6` -> 64 组 × 1 路 × 16 B = 1 KB）**：
  ```text
  31                  10 9         4 3    2 1    0
  +---------------------+-----------+------+------+
  |      TAG (22b)      | INDEX (6b)| WORD | BYTE |
  +---------------------+-----------+------+------+
  ```
- **2 路组相联（2-Way，`INDEX_BITS = 5` -> 32 组 × 2 路 × 16 B = 1 KB）**：
  ```text
  31                   9 8         4 3    2 1    0
  +---------------------+-----------+------+------+
  |      TAG (23b)      | INDEX (5b)| WORD | BYTE |
  +---------------------+-----------+------+------+
  ```

- **Byte Offset (`[1:0]`)**：字内字节定位（配合 `cpu_req_wstrb[3:0]` 支持局部字节写）。
- **Word Offset (`[3:2]`)**：从 128-bit 缓存行中挑选第 `0..3` 个 32-bit 字。
- **Index**：定位到 BRAM 的哪一组（Set）。
- **Tag**：与该组中存储的 `tag_mem` 比对，相等且 `valid == 1` 即 **Hit（命中）**！

### 2. 三类缺失（3C Miss）
1. **Compulsory Miss（强制冷缺失）**：数据第一次被访问，从未进过 Cache。
2. **Capacity Miss（容量缺失）**：工作集总大小超过了 Cache 容量。
3. **Conflict Miss（冲突缺失）**：不同地址恰好映射到同一个 `Index`（如相隔 1 KB 的 `0x0100` 与 `0x0500` 交替访问），在直接映射 Cache 中会互相踢出导致 **0% 命中率（抖动 / Thrashing）**；改用 **2 路组相联** 即可彻底消除！

---

## 三、写策略：Write-Back + Write-Allocate 与 Dirty Bit

本库两套 RTL 均采用高性能处理器最主流的 **Write-Back（写回）+ Write-Allocate（写分配）**：

- **Write Hit（写命中）**：只改 Cache 内部数据，**不立刻写主存**，同时将该行 `dirty` 置 `1`。
- **Write Miss（写缺失）**：先从主存把整行 128-bit 读进 Cache（Allocate），再按 `wstrb` 把 CPU 要写的字节合并进去，置 `dirty = 1`。
- **Dirty Eviction（脏行驱逐）**：当发生 Miss 且被替换掉的旧行满足 `valid == 1 && dirty == 1` 时，**必须先将旧行写回主存**（地址为 `{old_tag, index, 4'b0000}`），等写回完成后再读取新行！

---

## 四、为什么原教材代码不能直接上 FPGA？（5 处真实工程缺陷）

对比原 `dm_cache_fsm.sv`，我们在 `rtl/dm_cache.sv` 中修复了以下 5 个工程硬伤：

1. **锁存器推断 Bug**：原 `dm_cache_fsm.sv` 在 `always_comb` 中未给 `v_mem_req.valid` 赋默认值 `0`，综合工具会推断出锁存器。
2. **组合异步读无法映射 BRAM**：原 `dm_cache_data.sv` / `dm_cache_tag.sv` 写了 `assign data_read = data_mem[index]`，16 KB Cache 会吃光整颗芯片的 LUT；新版本改为**同步读 BRAM**（1 拍读延迟，`ST_IDLE` 发起读 -> `ST_TAG_CMP` 比对）。
3. **写回地址未行对齐**：原代码用 `{tag_read.tag, cpu_req.addr[13:0]}` 发写回地址，把低 4 位字节偏移带给了主存；新版本强制行对齐 `{tag_val, req_index, 4'b0000}`。
4. **缺少复位清空 Tag**：原代码靠仿真初始值为 0，实际 FPGA 软复位后残留的 `valid=1` 会读出脏数据；新版本加入 `ST_INIT` 状态，复位后自动遍历清空全部 `valid` 位。
5. **缺少字节写使能 `wstrb`**：新版本完整支持 4-bit `cpu_req_wstrb` 字节合并写。

---

## 五、状态机与 2-Way LRU 设计要点

### BRAM 友好型 7 态状态机

```text
  [ST_INIT] --(清完所有Set)--> [ST_IDLE] --(cpu_req_valid, 预读BRAM)--> [ST_TAG_CMP]
                                   ^                                       |     |
                                   |--------------(Hit: 1拍返回)-----------+     | (Miss)
                                   |                                             v
                             [ST_ALLOC_WAIT] <-- [ST_ALLOC_REQ] <--(Clean/Invalid)---+
                                                       ^                             | (Dirty!)
                                                       +--- [ST_WB_WAIT] <-- [ST_WB_REQ]
```

### 2-Way Set-Associative 的 1-bit True LRU
每组只需 1 bit `lru_mem[set]`（`0` = Way 0 更久未用，`1` = Way 1 更久未用）：
- **Miss 选牺牲路（Victim）**：优先选无效路（`!v0` 选 0，否则 `!v1` 选 1）；两路都有效时淘汰 `lru_rdata`。
- **更新 LRU**：无论哪一路命中或刚填完，立即把**另一路**记为 LRU（`lru_mem[set] <= ~used_way`）。

---

## 六、QuestaSim 仿真与实测对比

在 QuestaSim Transcript 中切换到 `Cache/` 目录后执行：

```tcl
do sim.tcl
```

[tb_cache.sv](tb/tb_cache.sv) 将 **1 KB Direct-Mapped** 与 **1 KB 2-Way LRU** 并行跑在完全相同的激励和黄金参考内存下，实测输出：

```text
CASE 1: compulsory miss + same-line hits passed
CASE 2: partial-byte write hit (wstrb) passed
CASE 3: dirty eviction & write-back persistence passed
CASE 4: 20-op Ping-Pong Thrashing Comparison:
        Direct-Mapped (1-Way): hits=0, misses=20 (0% hit rate - conflict thrashing!)
        2-Way Set-Assoc (LRU): hits=18, misses=2 (90% hit rate - conflict eliminated!)
CASE 5: 300-op randomized stress test passed
PASS tb_cache: ALL 5 TEST CASES PASSED
```

在 `wave.do` 波形中可以直接对比 `dm_hits`/`dm_misses` 与 `sa_hits`/`sa_misses` 在冲突访问时的巨大差距。
