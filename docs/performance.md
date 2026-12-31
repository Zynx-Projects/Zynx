# 性能测量记录（历史基线）

本文件记录 Zynx `macos-arm64` 上的一次历史性能测量（2026-12-09 与 2026-12-13），用于解释早期优化决策。

**这些数字不是当前版本的性能承诺，也不是 CI 门禁。** 源码规模、编译器功能和代码生成器此后仍在演进；运行环境、后台负载和硬件差异也会带来很大波动。需要当前数值时请按下面的命令重新测量，并在 PR 中连同环境一起记录。

## 复现测量

```text
# 用当前自举编译器测量各阶段耗时并生成 trace
./target/bootstrap-native/zynxc build --timings --profile /tmp/zynxc.zprof compiler_zx/zynx.zm -o /tmp/zynxc_bench
./target/bootstrap-native/zxprof summary /tmp/zynxc.zprof

# 在归档的 Rust 种子仓库做历史对照（可选，需要单独检出 Zynx-Seed）
cd ../Zynx-Seed && cargo test --release --test performance -- --ignored --nocapture
```

- 测量环境（2026-12-09）：macOS ARM64（Apple Silicon），目标 `macos-arm64`，编译器版本 `0.1.0`。
- `Rust 1.95.0` 仅是当时归档 Rust 种子仓库的工具链版本；当前主仓库构建不需要 Rust。
- 下列表格保留当时的原始测量值，日期以各小节标题为准。

## 2026-12-09：初始自举基线

### 编译器自举

| 步骤 | 墙钟时间中位数（ms） | 产物大小（字节） |
| --- | ---: | ---: |
| Rust 种子编译器编译自举编译器 | 536.4 | 941,601 |
| 初始自举编译器编译自身 | 19,144.8 | 1,321,377 |

### 自举编译器生成并运行的工作负载

| 工作负载 | 编译中位数（ms） | 产物大小（字节） | 运行中位数（ms） |
| --- | ---: | ---: | ---: |
| `arith_loop`（500 万次循环） | 647.4 | 49,953 | 62.4 |
| `call_heavy`（200 万次小函数调用） | 641.9 | 49,953 | 25.9 |
| `alloc_churn`（2 万次 alloc/free） | 644.6 | 49,953 | 3.3 |

### 规模扩展（初始基线）

| 形态 | N | 编译中位数（ms） | 产物大小（字节） |
| --- | ---: | ---: | ---: |
| 顶层函数 | 64 | 654.4 | 49,953 |
| 顶层函数 | 128 | 675.4 | 49,953 |
| 顶层函数 | 256 | 893.3 | 66,465 |
| 局部变量 | 128 | 662.8 | 49,953 |
| 局部变量 | 256 | 884.3 | 66,465 |
| 局部变量 | 512 | 1,134.9 | 82,977 |

## 2026-12-13：阶段归因与优化后

通过 `--timings`（基于 `std/time::clock_monotonic_ns()`）对自举编译器编译自身做了阶段归因。当时 `compiler_zx/` 约 19,400 行源码（当前已明显更大；不要把这一行数当作现状）。下表的 `linux-x64` 与 `windows-x64` 列是 **macOS ARM64 宿主上的交叉编译耗时**，不是目标平台本机运行数据。

| 阶段 | 优化前（`macos-arm64`） | 第一轮查表优化（`macos-arm64`） | 原生位运算优化后（`macos-arm64`） | 交叉编译（`-> linux-x64`） | 交叉编译（`-> windows-x64`） |
| --- | ---: | ---: | ---: | ---: | ---: |
| `load+parse` | 170.9 ms | 170.9 ms | 196.7 ms | 190.2 ms | 190.9 ms |
| `sema` | 277.4 ms | **71.0 ms**（-74%） | 77.3 ms | 75.3 ms | 75.6 ms |
| `codegen` | 186.7 ms | 194.2 ms | 196.8 ms | 175.8 ms | 179.1 ms |
| `emit` | **27,541.0 ms**（97.7%） | 2,192.7 ms（-92%） | **220.2 ms**（-99.2%） | **43.0 ms** | **42.8 ms** |
| **总耗时** | **28,176.1 ms** | 2,635.9 ms（10.7x） | **691.2 ms**（**40.8x**） | **484.5 ms** | **488.6 ms** |

### 当时的结论

1. **原生位运算让 `macos-arm64` 自举提速 40.8 倍（28.2s → 0.69s）**：用硬件位运算重写 `compiler_zx/native/sha256.zx` 后，`emit` 从 27,541 ms 降至 220.2 ms。剩余的 `emit` 时间主要来自 Mach-O `LC_CODE_SIGNATURE` 逐页 SHA-256 与 16 KiB 段对齐填充，尚未进一步细分。
2. **`sema` 通过确定性开放寻址哈希索引提速约 4 倍**：`find_item_by_name`、Pass 1 重名检测和重载候选收集由线性扫描改为查表，同时保持注册顺序。
3. **交叉编译到 `linux-x64` / `windows-x64` 约 0.49s**：低于当时的 Rust 种子基线。
4. **三个工作负载产物大小同为 49,953 字节**：`macos-arm64` Mach-O 使用 16 KiB（16,384 字节）段页对齐，当时的小程序都落入相同的页桶。
5. **分配器结论只对 macOS 成立**：早期 Linux 版 `alloc` 每次使用页对齐 `mmap`；之后 Linux x64 运行时加入了 2 MiB bump-slab 小对象分配器（`<= 64 KiB`），但需要用 Linux 实机重新测量 `alloc_churn` 验证。

## 当时采纳/未采纳的优化决策

- 已实施：用开放寻址索引优化符号查找；用原生位运算重写 SHA-256。
- 当时评估后**未启动**：IR/SSA 重构、寄存器分配器重写、完整分配器替换。原因是 `emit` 才是最大热点，且没有证据支持先做结构性重写。
- 长期建议：每次触及前端/语义/代码生成的较大改动后重跑基准；在新增 IR/LSRA 等结构变化前，先用 `--timings`/`--profile` 重新归因。不要把历史数值写死成 CI 阈值，避免共享 runner 抖动造成误报。

## 2026-12-21：Windows x64 原生实机基线（Phase 0）

在 Windows x64 实机上使用 `target\bootstrap-native\zynxc.exe`（v0.1.0，SHA-256 前缀 `88588812...`）编译 `compiler_zx/zynx.zm` 并通过 `--timings` 记录分阶段耗时。注意：本次测量直接写入 `target/phase0-tmp/`；由于本地未放置 `bootstrap/stage0/zynxc-windows-x64.exe`，未执行完整 `stage0 -> stage1 -> stage2 == stage3` 链。

- 测量环境：Windows 11 专业版 `10.0.26300`（64 位），Intel Core Ultra 9 275HX（24C/24T），31.4 GB RAM。
- 源码规模：`compiler_zx/` 共 **28,391** 行 `.zx`；`std/` 共 **1,588** 行 `.zx`。
- `windows-x64` 为 3 次运行取中位数；`linux-x64` 与 `macos-arm64` 为 Windows 宿主上的单次交叉编译测量。

| 阶段 | `windows-x64`（本机，3 次中位数 / 区间） | 交叉 `-> linux-x64` | 交叉 `-> macos-arm64` |
| --- | ---: | ---: | ---: |
| `load+parse` | 663.9 ms（583.0–674.4） | 639.2 ms | 639.2 ms |
| `sema` | 203.9 ms（203.7–211.7） | 205.4 ms | 203.0 ms |
| `codegen` | **1,132.2 ms**（1,124.5–1,140.9） | **1,144.6 ms** | **1,214.8 ms** |
| `emit` | 241.5 ms（236.9–253.3） | 212.1 ms | **1,414.6 ms** |
| **总耗时** | **2,253.5 ms**（2,152.8–2,263.8） | **2,202.0 ms** | **3,471.7 ms** |
| 产物大小 | 2,296,320 字节 | 2,298,280 字节 | 2,527,121 字节 |

### Phase 0 关键结论

1. **瓶颈已从 `emit` 转移至 `codegen`**：在本机 `windows-x64` 上，`codegen` 占总耗时约 **50.2%**（写入未落盘的前一组无 I/O 测量中约 55–56%，`1,149.9–1,155.3 ms`），而 `sema` 仅占约 9%。后续 Phase F 提速应先用 `--profile` / `zxprof` 细分 `codegen_x64.zx` 热点，而非优先重构 `sema` 或引入 `.zxi` 缓存。
2. **交叉 `macos-arm64` 的 `emit` 占比较高**（1,414.6 ms），主要与 Mach-O 逐页 ad-hoc SHA-256 签名及页对齐开销有关（本次未进一步细分）。
3. **测试与环境发现（测量时）**：Phase 0 当时 `zxtest` 实机跑得 48/49 通过，唯一失败为 `differential/006_dir_process_time`（该测试硬编码写入 `C:\Windows\Temp\zynx_diff_006`，在受限权限环境中返回拒绝访问）。该用例已于 `dc65ac0` 改为优先读取 `TEMP`/`TMP`（为空或不可写时回退到当前工作目录临时子目录），当前 `zxtest` 为 **58/58 全通过**。

## 2026-12-21：Phase F 优化后实测与基准（Windows x64）

在 `compiler_zx/native/codegen_x64.zx` 与 `codegen_arm64.zx` 中，将每个函数入口处全量清空 `xg_sym_off[0..g_syms_len]` 与 `xg_defer_base[0..g_stmts_len]` 的 O(F·N) 循环替换为脏列表追踪（O(函数内实际使用的符号/defer 数)），生成机器码语义完全一致。

| 阶段 | 优化前（Phase D+E 后） | 优化后（Phase F，3 次中位数 / 区间） | 变化 |
| --- | ---: | ---: | ---: |
| `load+parse` | 614.3 ms | 586.9 ms（582.3–618.7） | -4.5% |
| `sema` | 221.0 ms | 215.9 ms（215.5–217.0） | -2.3% |
| `codegen` | **1,290.9 ms** | **624.5 ms**（620.2–627.7） | **-51.6%（2.07×）** |
| `emit` | 191.4 ms | 162.8 ms（159.7–184.1） | -14.9% |
| **总耗时** | **2,317.8 ms** | **1,608.3 ms**（1,585.8–1,621.7） | **-30.6%** |

### `benchmarks/` 工作负载基线（Windows x64，2026-12-21）

| 基准 | 文件 | 编译选项 | 实测结果 |
| --- | --- | --- | --- |
| 1024×1024 稠密矩阵乘（`f64`） | `benchmarks/matmul_1024.zx` | `--unchecked` | `ok=true check=1.5 elapsed_ms=105163`（无 IR/SSA/LSRA 寄存器分配优化） |
| TCP 回显（1000 次回环往返） | `benchmarks/tcp_echo.zx` | 默认 | Windows x64: `ok=1000/1000 elapsed_ms=18`；Linux x64: `ok=1000/1000 elapsed_ms=38–48` |

## 2026-12-21：Linux x64 原生实机基线（v0.2.0）

在 Debian 13 Linux x64 虚拟机（`Linux debian 6.12.113+deb13-amd64`，16 vCPU，15 GiB RAM）上编译 `compiler_zx/zynx.zm` 并验证三目标跨平台确定性（`81b9225` 基线）：

| 阶段 | `linux-x64`（本机，3 次中位数 / 区间） | 交叉 `-> windows-x64` | 交叉 `-> macos-arm64` |
| --- | ---: | ---: | ---: |
| `load+parse` | 615.0 ms（610.3–651.2） | 649.9 ms | 604.8 ms |
| `sema` | 234.4 ms（231.9–249.9） | 243.0 ms | 227.8 ms |
| `codegen` | 675.7 ms（658.3–685.2） | 679.2 ms | 751.6 ms |
| `emit` | 247.6 ms（241.4–252.3） | 131.5 ms | 1,542.4 ms |
| **总耗时** | **1,793.0 ms**（1,748.2–1,812.4） | **1,703.8 ms** | **3,126.7 ms** |

- 跨操作系统逐字节一致（`81b9225`）：`linux-x64`（Windows 交叉 == Linux 本机 = `f578b609...`）、`windows-x64`（Windows 本机 == Linux 交叉 = `76ffbaeb...`）。
- 补齐 Linux 原生 `linux_syscall6` socket 后端后，Linux 实机 `zxtest --fixed-point` 为 **59/59 全通过**，`benchmarks/tcp_echo.zx` 连续两次通过（`48 ms` / `38 ms`）。

## 2026-12-21：`matmul_1024` 瓶颈定位与 mini-LSRA 提速

先通过 `N=512` / `N=1024` 受控对照确认瓶颈在于纯栈槽表达式代码生成与缺乏寄存器分配（而非缓存分块）：

- 优化前 `N=512`：`V0_real_mulInto` **`13,564 ms`**、`V1_hoist_rows` `8,971 ms`、`V3_tiled_64` `8,784 ms`、`V6_naive_ijk` `10,569 ms`、`V8_empty_loop` **`3,900 ms`**（仅空循环就占 `29.1 ns/it`）。
- 优化前 `N=1024`：`V0_real_baseline` **`105,163 ms`**、`V1_hoist_rows` `71,143 ms`、`V3_tiled_64` `70,519 ms`（仅快 0.88%）。

实施改动：`compiler_zx/native/x64_asm.zx` 增加 SIB `[base + idx*8]` 与直连 SSE2 `movsd` / `XMM8`–`XMM15` REX 编码；`compiler_zx/native/codegen_x64.zx` 加入无调用/无分支内层标量 `while` 循环寄存器提升（mini-LSRA + 冗余 `movsd`/GPR 拷贝消除，`-g` 自动回退）以及局部 `int` 简单 `while` 比较与 `+= imm`/`-= imm` 快路径；`std/math.zx::Matrix.mulInto` 改为行指针外提 + 4 行复用 `bRow[j]`（含尾部 `i < m` 处理）。

| 基准 | 优化前 | 优化后（Windows x64） | 优化后（Linux x64 VM） | 加速比 |
| --- | ---: | ---: | ---: | ---: |
| `N=512 V8_empty_loop` | 3,900 ms | **16 ms** | — | **243.8×** |
| `N=512 V1_hoist_rows` | 8,971 ms | **177 ms** | — | **50.7×** |
| `N=1024 V1_hoist_rows` | 71,143 ms | **1,369 ms** | — | **52.0×** |
| `N=1024 matmul_1024.zx`（`--unchecked`，3 次） | **105,163 ms** | **1,510 ms**（1,354–1,561） | **1,380 ms**（1,371–1,386） | **69.6×–77.7×**（`~1.56 GFLOP/s`） |
| `benchmarks/tcp_echo.zx` | 22 ms / 38–48 ms | 21 ms | 35 ms | — |
| 编译器自举（`s2 -> s3`，Windows x64） | 1,608.3 ms | **1,570.5 ms** | — | -2.4% |

注：`N=1024` 上 `V3_tiled_64` 在优化后为 `2,061 ms`（反而慢于 `V1` `1,369 ms`）；`N=1024` vs `N=1025`（`1,392 ms` vs `1,368 ms`）排除 4K/8K 缓存组冲突，下一步若要继续压至 1 秒内需考虑通用 IR/SSA 与向量化 SSE2/AVX2（显式无别名契约）。

## 2026-12-21：`52dc0d0`（`stage0` 轮换至 `0.2.1`）双端复核

- 提交 `52dc0d0` 为 Linux `clone` 补齐 `CLONE_SYSVSEM`（`0x210F00` → `0x250F00`）并将 `bootstrap/bootstrap.lock` 三平台 `stage0` 轮换至 `0.2.1`。
- Windows 本机重建并交叉编译的三平台产物与 `bootstrap/bootstrap.lock` 全部逐字节一致：`windows-x64`（`9489a63e...`）、`linux-x64`（`1c0324c7...`）、`macos-arm64`（`b12298c0...`）。
- 门禁与基准：Windows `zxtest` **`59/59`**；Debian 13 Linux 虚拟机 `zxtest --fixed-point` **`60/60`**，`matmul_1024` `1,346 ms`，`tcp_echo` `50 ms`。

## 2026-12-23：v0.6（M1–M4）Windows x64 复测与 `std/poll` 原型基准

- `benchmarks/poll_echo.zx`（Windows x64 IOCP，10,000 事件）：`handled=10000 elapsed_ms=56.2862`。
- `benchmarks/matmul_1024.zx`（Windows x64，`--unchecked`）：`ok=true check=1.5 elapsed_ms=1585`（与 2026-12-21 mini-LSRA 基线 `1,354–1,561 ms` 持平，未因资源安全、闭包 RC/drop 或容器析构改动回退）。
- Linux x64 与 macOS ARM64 在本机仅完成交叉编译确定性验证（含 ARM64 mini-LSRA `014_reg_loop_opt.zx`：`149,441 B` vs `-g` 回退 `184,961 B`），原生运行数据待对应 runner 执行。

## 2026-12-24：macOS ARM64 原生实机基线、`-O` 优化管线与 `X19`–`X28` 扩展

- 测量环境：macOS ARM64（Apple Silicon），`v0.6.0-alpha.1`（`bootstrap/stage0/zynxc-macos-arm64` v0.2.1 经 `--skip-stage0-hash` 自举）。
- 启用 Phase 0.5（ELF `PT_GNU_STACK`、PE `.reloc` + `DYNAMIC_BASE | HIGH_ENTROPY_VA` ASLR、`scripts/verify_binfmt.py`）、Phase 1–2（`compiler_zx/opt.zx`）、Phase 3（x64 + ARM64 汇编生成层窥孔与比较分支融合）及 Phase 4（ARM64 mini-LSRA 扩至 10 个 GPR `X19`–`X28`，支持 `for`/简单 `if`/标量调用与纯 `int` 叶子函数寄存器提升）。

| 指标 | 优化前（`-O0`，5 GPR `X19`–`X23`） | 优化后（`X19`–`X28` / `-O`） | 变化 |
| --- | ---: | ---: | ---: |
| `benchmarks/matmul_1024.zx`（`--unchecked`，ARM64） | `3,674 ms` | **`199 ms`**（`-O0`：`216 ms`；`-O`：`199 ms`） | **18.5×** |
| `matmul_1024` 产物体积（`macos-arm64`） | `165,953 B` | **`83,393 B`**（`-O`） | **-49.7%** |
| `001_hello` 体积（`macos-arm64`） | `83,393 B` | **`33,857 B`**（`-O`） | **-59.4%** |
| `001_hello` 体积（`linux-x64`） | `51,152 B` | **`18,384 B`**（`-O`） | **-64.1%** |
| `001_hello` 体积（`windows-x64`） | `52,224 B` | **`16,896 B`**（`-O`） | **-67.6%** |
| 自举编译 `compiler_zx/zynx.zm`（`macos-arm64`） | `699.3 ms`（`3,352,769 B`） | `-O0`：`779.0 ms`（`3,633,473 B`）；`-O`：`910.8 ms`（`opt=155.4 ms`，`3,336,257 B`） | `-O` 较 `-O0` 体积 `-8.2%` |

- `-O` 自举固定点验证：`sha256(zynxc_o2) == sha256(zynxc_o3)`（`99834a112e2e38fa8fe89552999fc3b98e9894fc7a5ddae9dfcd708d7e8ae8b5`）。

### 四级优化分层实测（`-O0` / `-O1` / `-O2`（`-O`）/ `-O3`，`0.6.0-alpha.2`）

| 指标 | `-O0`（默认） | `-O1` | `-O2` / `-O` | `-O3` |
| --- | ---: | ---: | ---: | ---: |
| 自举编译 `compiler_zx/zynx.zm`（总耗时 / `opt`） | `1,539.2 ms` / `0.0 ms` | `1,552.4 ms` / `75.5 ms` | `1,772.1 ms` / `311.5 ms` | `2,287.1 ms` / `788.8 ms` |
| 自举 `zynxc` 体积（`macos-arm64`） | `3,716,033 B` | `3,451,841 B` (`-7.1%`) | `3,402,305 B` (`-8.4%`) | `3,402,305 B` (`-8.4%`) |
| `032_opt_levels` Mach-O `__TEXT.__text` | `55,148 B` | `51,240 B` (`-7.1%`) | `47,188 B` (`-14.4%`) | **`45,776 B` (`-17.0%`)** |
| `032_opt_levels` Windows `.exe` | `56,832 B` | `52,736 B` | `49,664 B` | **`48,640 B` (`-14.4%`)** |
| `032_opt_levels` Linux ELF64 | `55,248 B` | `51,152 B` | `51,152 B` | **`47,056 B` (`-14.8%`)** |
| `001_hello`（Win / Lin / Mac） | `52,224 / 51,152 / 83,393 B` | `49,152 / 51,152 / 83,393 B` | `16,896 / 18,384 / 33,857 B` | `16,896 / 18,384 / 33,857 B` |
| `matmul_1024`（`--unchecked`，ARM64） | `387 ms` / `165,953 B` | `385 ms` / `149,441 B` | `388 ms` / `83,393 B` | `385 ms` / `83,393 B` |

- 注：本轮四级矩阵自举耗时与 `matmul_1024` 在同一电源/负载状态下连续测得（绝对毫秒受频率与负载影响，可横向比较各等级相对差异）。
- 三级优化自举固定点（`stage2 == stage3`）：
  - `-O1`：`435f8ce666396a512a1bf01f7a0cfb0e859d64d9b9cd8ec856e4b6aad5c2d614`
  - `-O2`：`3421f8ff4cc0f69c95efc067756e770a21c02393b419eb416b1f7a3212d7e3fa`
  - `-O3`：`d02cc8575df2b0eb6937b14ba6192a4dbe7f7a584a68f6a6cf791e8130c3a5ac`
- 全量 47 个正向用例 × 4 等级差分 `FAILS=0`；72/72 跨平台产物通过 `scripts/verify_binfmt.py`；`-O3` 除零/取余零/`INT_MIN / -1` 在 macOS/Docker Linux/Wine Windows 均以 **101** 退出。

## 2026-12-25：Windows x64 四级优化基线与 Phase 1–3 优化对照（`0.6.0-alpha.3`）

- 基线提交：`93816f0`（`stage0 v0.2.2` 锁定自举）；改动内容：`compiler_zx/opt.zx` 引入 epoch 戳记 O(1) `opt_cp_*` 查表、每函数 flag 缓存、`-O2`/`-O3` 纯 DCE 收尾、补齐 `opt_dce_block` 循环/defer 子表达式递归、扩展定宽整数折叠/传播/内联（`TY_U64` 保守跳过高位有符号敏感运算；浮点仅原样传播 `EX_FLOAT` 字面量 `sval`，禁止浮点代数化简与十进制往返折叠）以及最多 2 轮增量纯叶子包装链内联再发现；`compiler_zx/main.zx` 统一全部退出码 `3` 写失败路径提示；`scripts/bootstrap_selfhosted.{sh,ps1}` 对齐 `verify_binfmt.py` 与临时 `ZXA1` `.zp` 冒烟门禁。
- 改动后自举不动点：`sha256(zynxc_2) == sha256(zynxc_3)` = `adb20fa5716fb123e3bff1c3c9768be72b5794ad8cc1f8b19bf7b1a43e6594e1`。

### 自举编译 `compiler_zx/zynx.zm`（Windows x64，3 次中位数 / 区间）

| 等级 | 改动前 `opt` | 改动后 `opt` | `opt` 变化 | 改动前 `total` | 改动后 `total` | 产物大小（前 → 后） |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| `-O0` | `0.0 ms` | `0.0 ms` | — | `2,261.5 ms`（`2,242.0–2,261.5`） | `2,246.2 ms`（`2,235.3–2,246.2`） | `3,321,344 → 3,336,192 B` |
| `-O1` | `128.1 ms`（`123.8–128.1`） | `135.2 ms`（`130.8–135.2`） | `+5.5%` | `2,338.6 ms`（`2,315.5–2,338.6`） | `2,354.1 ms`（`2,339.9–2,354.1`） | `3,042,816 → 3,055,616 B` |
| `-O2` | `539.6 ms`（`533.2–539.6`） | **`410.7 ms`**（`383.3–410.7`） | **`-23.9%`** | `2,740.8 ms`（`2,729.6–2,740.8`） | `2,677.7 ms`（`2,595.4–2,677.7`） | `2,995,200 → 3,007,488 B` |
| `-O3` | `1,377.4 ms`（`1,364.0–1,377.4`） | **`1,050.2 ms`**（`943.4–1,050.2`） | **`-23.8%`** | `3,583.6 ms`（`3,553.6–3,583.6`） | `3,429.7 ms`（`3,150.2–3,429.7`） | `2,992,128 → 3,004,416 B` |

- 确定性：改动后四个等级连续 3 次构建 SHA-256 均逐字节一致（`-O0`: `cb9894d153edc3d1...`、`-O1`: `bd75bb325f8c4c88...`、`-O2`: `6a3af2a50deb2544...`、`-O3`: `8ea21215428b841a...`）。
- 产物微增约 `+12–15 KB` 来自 `opt.zx` 新增的定宽整数/epoch 索引逻辑本身；剩余 `-O3` `opt` 耗时主要来自最多 6 轮全 AST 遍历（而非 `opt_cp_*` 平方级查表），进一步压低运行与编译开销依赖 v0.7 独立 `ZIR` 里程碑。

### `benchmarks/matmul_1024.zx`（Windows x64，`--unchecked`，5 次中位数 / 区间）

| 等级 | 产物体积 | 改动前（5 次中位数 / 区间） | 改动后（5 次中位数 / 区间） |
| --- | ---: | ---: | ---: |
| `-O0` | `125,952 B` | `1,308 ms`（`1,304–1,326`） | `1,335 ms`（`1,313–1,402`） |
| `-O1` | `115,712 B` | `1,370 ms`（`1,333–1,456`） | `1,307 ms`（`1,306–1,340`） |
| `-O2` | `51,712 B` | `1,325 ms`（`1,309–1,701`） | `1,310 ms`（`1,305–1,337`） |
| `-O3` | `51,712 B` | `1,313 ms`（`1,310–1,337`） | `1,324 ms`（`1,305–1,345`） |

- 注：此前单次测得 `-O3` `1,544 ms` 经 5 次采样确认属于系统调度抖动，不存在 `-O3` 代码生成回退；四等级运行时间均由 mini-LSRA 主导且保持持平。

### 小中型用例体积与跨目标校验（改动后）

| 用例 | `-O0` | `-O1` | `-O2` | `-O3` |
| --- | ---: | ---: | ---: | ---: |
| `001_hello` | `52,224 B` | `49,152 B` | `16,896 B` | `16,896 B` |
| `031_opt_pipeline` | `58,368 B` | `53,248 B` | `22,528 B` | `21,504 B` |
| `032_opt_levels` | `56,832 B` | `52,736 B` | `49,664 B` | `48,640 B` |
| `033_opt_fixed_width_and_inlining` | `56,320 B` | `52,736 B` | `49,664 B` | `49,664 B` |

- `001`/`031`/`032`/`033` 在 `-O0`–`-O3` 四个等级输出全部一致；`-O3` 下动态除零、取余零、`INT_MIN / -1` 均以退出码 **101** 退出。
- `032`/`033` 的 `-O3` 三端产物（`windows-x64` / `linux-x64` / `macos-arm64`）6/6 通过 `scripts/verify_binfmt.py`。
- `zxtest --opt --binfmt-verify`（已切换为纯 Zynx `lib/zynx_binfmt/verify.zx`，零 Python）：**`152 passed, 0 failed`**（`exit=0`）；三端 × 6 种产物 + `zxpkg pack` `ZXA1` `.zp`（共 19 个产物）与 `scripts/verify_binfmt.py` 交叉校验全部 `exit=0`，14 项负例/篡改校验全通过。

## 2026-12-29：ARM64 双平台优化与全架构 Internal ABI v2 实测

- 测量环境：
  - `macos-arm64`：`Darwin 25.6.0 RELEASE_ARM64_T8142 arm64`（Apple Silicon，页大小 `16384 B`）。
  - `linux-arm64`：Debian 13 `6.12.111+deb13-arm64 aarch64` 虚拟机（8 vCPU，`7.7 GiB` RAM，页大小 `4096 B`）。
- 本轮主要改动：
  - 架构与运行时拆分：`runtime_<arch>.zx` 仅保留跨系统指令集逻辑，`runtime_<os>_<arch>.zx` 拆分至 `macos-arm64`、`linux-arm64`、`linux-x64`、`windows-x64` 四个目标。
  - 全目标原生 **Internal ABI v2**（ARM64：`X0..X7` / `D0..D7` / `S0..S7` / `X8` sret；SysV AMD64：`RDI..R9` / `XMM0..XMM7`；Win64：位置槽 `RCX/XMM0..R9/XMM3` + 32B shadow space；闭包 `env_ptr` 统一置于末尾，见 [adr-abi-v2.md](adr-abi-v2.md)）。
  - ARM64 Phases 0–4 优化：`ART_CAT_*` 按需裁剪、Linux vDSO `DT_GNU_HASH`、数学内建（`floor`/`ceil`/`round`/`absFloat`/`sqrtFloat`）、内联 64B `zeroBytes`、`sha256.zx` 优化、`obj_writer.zx` FNV-1a 外部符号哈希表、NEON `2d` AXPY 与 `4×8` `matmul` 内核（默认 `--fp-contract=off` 严格 IEEE-754，`--fp-contract=fast` 可选 `fmadd`/`fmla.2d`），以及新增 `--page-size 4096|16384|65536`、`--target-cpu`、`--target-feature`。
  - ZIR 升级与缺陷修复：O(N log N) 归并排序、`X19..X28` / `D8..D15` 寄存器池、`zir.zx` 嵌套调用参数暂存修复、`arm64_asm.zx` `INT64_MIN` 取负溢出修复，以及四目标 `run_cmd_capture_raw` 栈帧重叠修复。

### 编译器自举耗时（`compiler_zx/zynx.zm`，单次 `--timings`）

| 路径 | `load+parse` | `sema` | `opt` | `codegen` | `emit` | **总耗时** | 产物大小 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `mac -> mac -O0` | `273.1 ms` | `188.5 ms` | `0.0 ms` | `239.0 ms` | `358.7 ms` | **`1,059.5 ms`** | — |
| `mac -> mac -O2` | `268.0 ms` | `185.3 ms` | `136.7 ms` | `232.0 ms` | `328.4 ms` | **`1,150.5 ms`** | `4,277,377 B` |
| `mac -> lin -O0` | `272.5 ms` | `186.9 ms` | `0.0 ms` | `237.5 ms` | `11.3 ms` | **`708.4 ms`** | — |
| `mac -> lin -O2` | `269.2 ms` | `187.3 ms` | `135.6 ms` | `228.5 ms` | `11.2 ms` | **`831.9 ms`** | `4,217,920 B` |
| `lin -> lin -O0` | `274.4 ms` | `191.1 ms` | `0.0 ms` | `250.1 ms` | `15.1 ms` | **`730.9 ms`** | — |
| `lin -> lin -O2` | `269.3 ms` | `186.3 ms` | `135.9 ms` | `237.3 ms` | `12.0 ms` | **`840.9 ms`** | `4,217,920 B` |
| `lin -> mac -O2` | `272.2 ms` | `187.6 ms` | `137.4 ms` | `238.1 ms` | `350.2 ms` | **`1,185.8 ms`** | `4,277,377 B` |

- 双向跨系统逐字节确定性（统一相对路径 `--std-dir std compiler_zx/zynx.zm -O2`）：
  - `linux-arm64`（`macOS -> linux-arm64 == Linux s2 == Linux s3`）：`d24627f5cbd2748f9ad35b5d88522e1c258f418f5fed8eeb708142e05360de51`
  - `macos-arm64`（`Linux -> macos-arm64 == macOS native`）：`8674d73e4eff43be9057568ba33cbaf7a69a5a54121220e4367a7dfecbc8f7fb`

### 产物体积、微基准与工作负载（优化前基线 → 本轮 ABI v2 实测）

| 指标 | `macos-arm64`（前 → 后） | `linux-arm64`（前 → 后） | 备注 |
| --- | ---: | ---: | --- |
| `hello`（`-O2`） | `50,385 B` → **`33,345 B`** | `131,488 B` → **`5,632 B`** | macOS 仅链接 `libSystem.B.dylib`；Linux 静态 ELF64（`PT_LOAD Align=0x10000`, `GNU_STACK RW`） |
| `alloc_10k_1k` | `811 µs`（`misalign16=0`） | `1,129 µs` → **`340 µs`**（`misalign16=0`） | 16B 对齐分配 |
| `zeroBytes_8MiB`（冷 / 热） | `28,757 µs` → **`1,683 µs`** / **`874 µs`** | `56,436 µs` → **`793 µs`** / **`215 µs`** | 内联 64B 清零 |
| `copy_bytes_8MiB`（冷 / 热） | `2,807 µs` / **`852 µs`** | `1,052 µs` / **`427 µs`** | — |
| `clock_1M` | **`23,129 µs`**（`~23 ms`） | `263 ms` → **`34,069 µs`**（`~34 ms`） | Linux 启用 vDSO `DT_GNU_HASH` |
| `matmul_1024 -O0`（`--unchecked`） | `350 ms` | `347 ms` | NEON `4×8` 内核（严格 IEEE-754） |
| `matmul_1024 -O2`（`--unchecked`） | `382 ms` → **`141 ms`** | `393 ms` → **`144 ms`** | 严格 IEEE-754（`--fp-contract=off`） |
| `matmul_1024 -O3`（`--unchecked`） | **`142 ms`** | **`143 ms`** | — |
| `matmul_1024 -O2 --fp-contract=fast` | **`92 ms`** | **`104 ms`** | 允许 `fmadd`/`fmla.2d` |
| `matmul_1024 -O2 -g` | `7,312 ms` | `8,763 ms` | `-g` 强制降回 `-O0` |
| `tcp_echo`（1,000 次往返） | **`36 ms`** | **`38 ms`** | `ok=1000/1000` |
| `poll_echo`（10,000 事件） | `kqueue` `handled=10000` | `epoll` `handled=10000` | — |

- 门禁验证：
  - `zxtest --opt --binfmt-verify`：macOS ARM64 **`209 passed, 0 failed`**，Linux ARM64 **`209 passed, 0 failed`**。
  - `--zir -O2` 全量 `.out` 差分：macOS ARM64 **`47 passed, 0 failed`**，Linux ARM64 **`47 passed, 0 failed`**。
  - macOS `codesign --verify --strict --verbose=2` 通过（`zynxc` 与 `zxtest`）。
  - x86-64 静态输出校验（`scripts/verify_binfmt.py`）：`022`、`049`、`zxtest` 的 `ELF64-exe` 与 `PE32+-exe` 全部通过（x86-64 实机运行待对应 runner 验证）。

## 已知限制

- 没有峰值内存测量：当前工具链未提供跨平台 RSS 采样。若需要，应先扩展测量工具，并区分目标程序与编译器的内存。
- 未分离冷/热缓存、CPU 频率与首次运行开销；使用中位数只能降低单次抖动。
- 早期小节（2026-12-09 / 2026-12-13）中的 `linux-x64` / `windows-x64` 为 macOS 交叉编译耗时；2026-12-21 已补充 Windows x64 与 Linux x64 的原生实机数据。
- 本文件不覆盖当前最新源码；除非明确标注了日期与环境，否则不要把其中的绝对时间或文件大小当作回归基线。

## 2026-12-30：WASM32 后端与编译器峰值内存实测（Windows x64 + Node.js v24.13.0）

| 指标 | 实测值 | 备注 |
| --- | ---: | --- |
| `windows-x64` `zynxc.exe` 自编峰值工作集 | **`125.1 MiB`** | `4.06 s`；远低于 32 位宿主 2–3 GiB 地址空间上限 |
| `001_hello.zx` → `wasm32-browser` | **`1,840 B`** | 无外部工具链；`imports=2`（`write`/`exit`） |
| `001_hello.zx` → `wasm32-wasi` | **`1,928 B`** | `imports=2`（`fd_write`/`proc_exit`） |
| `zynxc.wasm`（`-O0`，16 MiB 影子栈） | **`4,856,081 B`**（`4.63 MiB`） | `gen2 == gen3` 逐字节固定点一致 |
| `zynxc.wasm` 编译 `hello.zx`（虚拟 `std/`） | **`107.5 ms`** | 产出 `1,817 B` `/out.wasm` 并执行通过 |
| `zynxc.wasm` 自编 `compiler_zx/main.zx` | **`4.16 s`** | 峰值线性内存 **`332.4 MiB`**（`--wasm-stack-size 16777216 --wasm-initial-memory 512`） |

## 2026-12-31：`v0.7.0` 正式版发布前 Windows x64 + WASM32 实测（`2f2fdb6` 基线）

- 测量环境：Windows x64，Intel Core Ultra 9 275HX（24C/24T），`31.4 GiB` RAM，Node.js `v24.13.0`。
- 代码规模：`compiler_zx/` `76,376` 行 `.zx`；`std/` `12,846` 行 `.zx`。

| 指标 | `-O0` | `-O1` | `-O2` | `-O3` |
| --- | ---: | ---: | ---: | ---: |
| 自编译 `compiler_zx/main.zx`（3 次中位数） | `5,667.2 ms` | `6,109.0 ms` | `6,953.8 ms` | `7,920.5 ms` |
| 自编译 `zynxc.exe` 体积 | `6,846,976 B` | `6,281,216 B` | `6,195,200 B` | `6,196,224 B` |
| 自编译峰值工作集 | `178.7 MiB` | `178.1 MiB` | `178.1 MiB` | `178.0 MiB` |
| `matmul_1024`（`--unchecked`，5 次中位数） | `1,311 ms` | `1,302 ms` | `1,304 ms` | `1,303 ms` |
| `matmul_1024` 体积 | `268,288 B` | `251,904 B` | `52,736 B` | `52,736 B` |
| `001_hello.zx`（Windows x64） | `53,248 B` | `49,664 B` | `15,360 B` | `15,360 B` |

- `poll_echo.zx`（IOCP `10,000` 事件，`-O2`，5 次中位数）：**`22.0 ms`**（区间 `21.7–58.6 ms`，体积 `57,856 B`）。
- `001_hello.zx`（WASM32 `-O2`）：`wasm32-browser` `1,875 B`，`wasm32-wasi` `1,963 B`。
- `zynxc.wasm`（Node.js `v24.13.0`，5 次）：`-O0` `6,189,327 B`（模块编译 `21.6 ms`，`hello.zx` 中位数 `13.6 ms` [冷 `115.5 ms` → 热 `12.0 ms`]）；`-O2` `6,086,591 B`（模块编译 `4.5 ms`，`hello.zx` 中位数 `14.0 ms` [冷 `100.5 ms` → 热 `12.9 ms`]）。
- 交叉自编译（`-O2`，单次）：`linux-x64` `7,069.9 ms` (`6,198,752 B`) · `linux-arm64` `6,820.6 ms` (`6,312,024 B`) · `macos-arm64` `9,260.8 ms` (`6,407,473 B`) · `windows-x86` `7,269.6 ms` (`8,197,632 B`) · `linux-x86` `7,161.8 ms` (`8,081,280 B`) · `wasm32-browser` `9,363.1 ms` (`6,086,591 B`)。

