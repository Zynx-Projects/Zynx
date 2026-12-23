# Zynx 项目开发原案（历史存档）

> **状态：已归档，仅用于追溯。**
>
> 本文件是 v0.1 早期（Rust 宿主编译器 + C99 后端阶段）的项目计划摘要，已被当前实现与文档取代。当前规范请从 [Agent.md](../../Agent.md)、[README.md](../../README.md)、[docs/grammar.md](../../docs/grammar.md) 和 [docs/design.md](../../docs/design.md) 开始阅读。

## 原案目标

- 做一门面向系统底层、工具链与跨平台程序的静态编译型语言，融合 C/C++ 的底层控制、Go 风格的切片/`defer` 与 Rust 风格的代数数据类型/`match`。
- 以可自举为硬约束：先把语言写进编译器，再由编译器重写自身，并验证 `sha256(compiler_2) == sha256(compiler_3)`。
- 源文件后缀 `.zx`，编译器命令 `zynxc`，早期阶段依次拆分为词法/AST、解析器、语义分析、C99 生成与自举的重写里程碑（Task 1–5）。

## 当前对应关系

| 原案主题 | 当前实现/文档 |
| --- | --- |
| Rust 种子编译器 `bootstrap_rs/`、C99 后端 `codegen_c.rs`、`runtime/` | 已迁出并归档到 [`Zynx-Seed`](https://github.com/Zynx-Projects/Seed.git)；主仓库不再包含 Rust/C 实现 |
| 自举编译器 `compiler_zx/` | 现在是模块化纯 Zynx 原生编译器（`zynx.zm` + 管线模块 + `native/*`），实现见 [docs/design.md](../../docs/design.md) |
| 原始 23 个关键字的语言规范 | 已扩展为 43 个；以 [docs/grammar.md](../../docs/grammar.md) 为唯一权威 |
| 最初“单文件、无 import”的范围 | 已支持多文件 `import`、`.zm` 清单与外部 `std/`；规则以 [docs/module-loader.md](../../docs/module-loader.md) 为准 |
| C99 代码生成与 `cc` 链接 | 当前是手写 x86-64 / ARM64 机器码与 PE32+/ELF64/Mach-O 封装，不调用外部工具链 |
| 三阶段 SHA-256 不动点 | 仍保留：`scripts/bootstrap_selfhosted.{sh,ps1}`，见 [bootstrap/README.md](../../bootstrap/README.md) |
| Task 3–5 的多 Agent 分工 | 见同目录 [multi-agent-plan.md](multi-agent-plan.md)（同样为历史存档） |

## 为什么仍然保留

原始构思和里程碑只用于解释设计来历与提交历史。**不要**从本文件的旧目录树、关键字数量、C99 类型映射或 `codegen_c.rs` 操作步骤推导今天的实现；这些内容在当时有效，现已不再成立。需要审计早期代码时，请查看归档仓库 `Zynx-Seed` 及其 git 历史。
