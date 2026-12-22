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

## 已知限制

- 没有峰值内存测量：当前工具链未提供跨平台 RSS 采样。若需要，应先扩展测量工具，并区分目标程序与编译器的内存。
- 未分离冷/热缓存、CPU 频率与首次运行开销；使用中位数只能降低单次抖动。
- 早期小节（2026-12-09 / 2026-12-13）中的 `linux-x64` / `windows-x64` 为 macOS 交叉编译耗时；2026-12-21 已补充 Windows x64 与 Linux x64 的原生实机数据。
- 本文件不覆盖当前最新源码；除非明确标注了日期与环境，否则不要把其中的绝对时间或文件大小当作回归基线。
