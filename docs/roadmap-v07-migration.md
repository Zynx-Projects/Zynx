# v0.7 标准库迁移骨架与准备说明

本文件对应 Zynx v0.6 计划第 #12 项，仅记录 **v0.7 移除前的非破坏性迁移准备**。
**v0.6 不从 `std/` 删除任何已标记 deprecated 的模块或符号**，保证现有项目与自举测试零破坏迁移。

## 1. 迁出清单（v0.6 冻结 → v0.7 拆包）

| 原位置（v0.6 保留并标记 deprecated） | 目标独立离线包（`.zp`） | 迁移状态（v0.6） | 备注 |
| --- | --- | --- | --- |
| `std/crypto.zx`（含熵函数转接） | `zx-crypto` | 冻结，仅安全修复；熵函数优先用 `std/entropy` | 仍注明“未经独立第三方安全审计”，v0.7 拆出为独立 `.zp` 库包 |
| `std/math.zx`：`Complex`、`Matrix`（第 690 行起） | `zx-matrix` | 标记 deprecated (v0.6) | 基础标量数学与 FDLIBM 超越函数留在 `std/math` |
| `std/net.zx`：`HttpRequestLine`、`parseHttpRequestLine`（第 597 行起） | `zx-http` | 标记 deprecated (v0.6) | 底层 TCP/UDP/socket 原语留在 `std/net`，I/O 多路复用见 `std/poll` |

## 2. 独立包目录骨架（基于 v0.6 离线 `zxpkg`）

v0.6 已将 `zxpkg` 定型为离线、确定性的 `.zp` 库包封装与导入工具（`pack` / `import` / `verify` / `list`），三个迁移包均按统一 `lib` 结构准备：

```text
zx-crypto/
├── manifest.zm       # name = "zx-crypto", version = "0.1.0", kind = "lib", exports = ["src/lib.zx"]
└── src/
    └── lib.zx        # 由 std/crypto.zx 迁出；std/entropy 与 std/mem 作为隐式工具链依赖，不打入 .zp

zx-matrix/
├── manifest.zm       # name = "zx-matrix", version = "0.1.0", kind = "lib", exports = ["src/lib.zx"]
└── src/
    └── lib.zx        # 由 std/math.zx 中 Complex / Matrix 段迁出；复用 std/math 标量函数

zx-http/
├── manifest.zm       # name = "zx-http", version = "0.1.0", kind = "lib", exports = ["src/lib.zx"]
└── src/
    └── lib.zx        # 由 std/net.zx 中 HttpRequestLine / parseHttpRequestLine 段迁出
```

## 3. v0.7 迁出与验证步骤（供下个大版本执行）

1. 按上表复制源码到独立仓库或子目录，补充最小 `manifest.zm`（`kind = "lib"`）与回归测试。
2. 用 `zxpkg pack --dir <pkg> -o <pkg>-0.1.0.zp` 生成确定性 `.zp` 包并记录 SHA-256。
3. 在消费者项目中执行 `zxpkg import <pkg>-0.1.0.zp --sha256 <hex>`、`zxpkg verify`、`zxpkg list`，确认 `deps/<name>/`、`zynx.zm` 与 TOML `zynx.lock`（`lock_version = 2`）三处一致。
4. 在 `std/` 中保留一个 minor 过渡期的弃用提示或直接按 SemVer `0.7.0` 移除，并同步更新 `bootstrap/bootstrap.lock` 中的 `std_hash`、相关测试与文档。

## 4. 其它 v0.7 预排期破坏性变更

- `W0205`（拷贝/捕获带 `~Class()` 的类型未标注 `@allow("copy")`）计划在 v0.7 从默认警告升级为默认错误（`E0248`）。
- 闭包 `Fn` 与 `ZIR` 优化管线（见 [adr-zir-optimizer.md](adr-zir-optimizer.md)）及 `async/await` 状态机（见 [adr-async-await.md](adr-async-await.md)）在 v0.7 视实测进展推进。
