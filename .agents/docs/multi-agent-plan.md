# Zynx 多 Agent 协作计划（历史存档：Task 3–5）

> **状态：已归档，仅用于追溯。**
>
> 这是早期用 Rust 种子 + C99 后端完成 Task 3–5 的分工与交接协议，所有里程碑已结束，文件布局也已迁出主仓库。**当前协作规则请看 [Agent.md](../../Agent.md)**，不要按本文件中的 `src/*.rs`、`runtime/`、Cargo 命令或旧所有权表操作。

## 归档范围

- 原计划服务于语义分析、C99 代码生成、端到端测试与第二代自举。
- 当时的所有权表覆盖 `bootstrap_rs/src/*.rs`、`runtime/zynx_rt.h`、`codegen_c.rs` 与 `compiler_zx/main.zx`；这些路径中的前几项已迁至 [`Zynx-Seed`](https://github.com/Zynx-Projects/Seed.git)，`compiler_zx/` 则已是模块化原生编译器。
- 旧的验收命令（`cargo fmt`、`cargo clippy`、`cargo test`、`cc -fsyntax-only`、`scripts/bootstrap.ps1`）只适用于当时；当前验证入口是 `bash scripts/bootstrap_selfhosted.sh` 与 `target/bootstrap-native/zxtest`，见 [Agent.md](../../Agent.md)。

## 仍然有效的协作原则

以下原则来自本计划，仍保留在 [Agent.md](../../Agent.md) 中：

1. **接口先行**：AST/侧表、原生 ABI、运行时原语、CLI/清单契约先写进权威文档，再并行实现。
2. **单一 writer**：同一文件同一时间只允许一个 agent 修改；跨文件改动由 lead 协调。
3. **小步可验证**：每个提交能独立构建/测试；不把失败测试或半成品接口合入 `main`。
4. **证据驱动**：完成 = 代码 + 测试 + 实际命令输出 + 文档同步。
5. **确定性不可回退**：禁止依赖哈希遍历顺序、时间戳、绝对路径或随机命名。
6. **独立复核**：跨模块改动由非作者复跑验收。
7. **不为并行而并行**：依赖未冻结时先冻结契约或做垂直切片。

## 当前角色与文件所有权

当前所有权/模块边界以 [Agent.md](../../Agent.md) 的仓库地图与任务工作流为准。当前编译器的阶段顺序是：

```text
module.zx -> lexer.zx/ast.zx -> parser.zx -> sema.zx -> native/* -> main.zx
```

共享的 AST/类型/符号 arena 位于 `compiler_zx/ast.zx`、`compiler_zx/sema.zx`，下游阶段只引用上游；各模块职责与错误码见 [docs/design.md](../../docs/design.md)。
