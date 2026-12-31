# v0.7 标准库迁移骨架与准备说明

本文件记录 Zynx v0.7 拆包与破坏性变更的迁移状态。Zynx `v0.6.0` 已提前完成 `std/` 拆包、旧弃用 API 清理、`W0205 -> E0248`、可选启用 `ZIR`（x86-64 + ARM64）、`async`/`await` MVP、`ffi_call_abi`/`ZXA1` 与无限制 MSVC 风格 `@asm` 内联汇编块落地。

## 1. 迁出清单（v0.6 冻结 → v0.7 拆包）

| 原位置（v0.6 保留并标记 deprecated） | 目标独立离线包（`.zp`） | 迁移状态（v0.6） | 备注 |
| --- | --- | --- | --- |
| 原扁平路径 `std/crypto.zx`（含熵函数转接） | `zx-crypto` | **已完成迁出**（`Zynx-Packages/packages/zx-crypto`） | 已从 `std/` 删除；仍注明“未经独立第三方安全审计” |
| 原扁平路径 `std/math.zx`：`Complex`、`Matrix` | `zx-matrix` | **已完成迁出**（`Zynx-Packages/packages/zx-matrix`） | 基础标量数学与 FDLIBM 超越函数留在 `std/math/math` |
| 原扁平路径 `std/net.zx`：`HttpRequestLine`、`parseHttpRequestLine` | `zx-http` | **已完成迁出**（`Zynx-Packages/packages/zx-http`） | 底层 TCP/UDP/套接字原语留在 `std/net/net`，I/O 多路复用见 `std/sync/poll` |

## 2. 独立包目录骨架（基于 v0.6 离线 `zxpkg`）

v0.6 已将 `zxpkg` 定型为离线、确定性的 `.zp` 库包封装与导入工具（`pack` / `import` / `verify` / `list`），三个迁移包均按统一 `lib` 结构准备：

```text
zx-crypto/
├── manifest.zm       # name = "zx-crypto", version = "0.1.0", kind = "lib", exports = ["src/lib.zx"]
└── src/
    └── lib.zx        # 由原 std/crypto.zx 迁出；std/math/entropy 与 std/core/mem 作为隐式工具链依赖，不打入 .zp

zx-matrix/
├── manifest.zm       # name = "zx-matrix", version = "0.1.0", kind = "lib", exports = ["src/lib.zx"]
└── src/
    └── lib.zx        # 由原 std/math.zx 中 Complex / Matrix 段迁出；复用 std/math/math 标量函数

zx-http/
├── manifest.zm       # name = "zx-http", version = "0.1.0", kind = "lib", exports = ["src/lib.zx"]
└── src/
    └── lib.zx        # 由原 std/net.zx 中 HttpRequestLine / parseHttpRequestLine 段迁出
```

## 3. v0.7 迁出与验证步骤（供下个大版本执行）

1. 按上表复制源码到独立仓库或子目录，补充最小 `manifest.zm`（`kind = "lib"`）与回归测试。
2. 用 `zxpkg pack --dir <pkg> -o <pkg>-0.1.0.zp` 生成确定性 `.zp` 包并记录 SHA-256。
3. 在消费者项目中执行 `zxpkg import <pkg>-0.1.0.zp --sha256 <hex>`、`zxpkg verify`、`zxpkg list`，确认 `deps/<name>/`、`zynx.zm` 与 TOML `zynx.lock`（`lock_version = 2`）三处一致。
4. 在 `std/` 中保留一个 minor 过渡期的弃用提示或直接按 SemVer `0.7.0` 移除，并同步更新 `bootstrap/bootstrap.lock` 中的 `std_hash`、相关测试与文档。

## 4. 其它 v0.7 变更状态

- **已清理旧非泛型/弃用 API**：`std/collections/*`（`IntList`/`StrIntMap`）、`std/core/result`（`OptionInt`/`ResultInt`/`ResultStr` 及辅助函数）、`std/sync/async`（`IntChannel` 及 `chan_*`）与 `std/sys/ffi`（`lastDlError`）中的旧接口已从 `std/` 删除并迁移测试至泛型/线程安全替代品；`std/sync/async::Executor`（无 OS 轮询的轻量协作式任务循环）与 `std/sys/ffi::dl_error`（内部加锁原语）暂保留。
- `W0205`（拷贝/捕获带 `~Class()` 的类型未标注 `@allow("copy")`）：**已升级为默认错误 `E0248`**（`compiler_zx/sema.zx`）。
- `ZIR` 优化管线（见 [adr-zir-optimizer.md](adr-zir-optimizer.md)）：**已实现可选启用的 x86-64 与 ARM64 标量原型**（`--zir` / `--emit=zir`，覆盖 `i64`/`bool`/`f64`/`void`，默认仍走直降路径）；聚合体/取地址 SSA、循环不变量外提、聚合体 ABI 与 v0.8 SIMD 向量化仍待后续推进。
- `async/await` 状态机（见 [adr-async-await.md](adr-async-await.md)）：**已实现上下文关键字状态机降低、`std/sync/async::Reactor` 及取消安全局部析构追踪**（错误码 `E0250`，保持 43 个保留关键字；支持 `void` `async fn`、运行时 `__defer_n` 顶层 LIFO `defer`、`__init_*` / `__active_fut` 幂等 `<name>__cancel` 自动作用域/显式取消析构及 `if`/`while`/`loop` 内 `.await`）；泛型 `async fn`、`for`/嵌套表达式 `.await` 与跨 `.await` 借用检查仍待后续完善。
