# Zynx 注释规范与 `zxdoc` 规划

> 权威文档：本文定义 Zynx 的注释层级、文档注释结构、工程标记以及 `zxfmt` / `zxdoc` / `zxtest` 配合路线。命名与风格见 [style.md](./style.md)；运行时安全陷阱见 [runtime-semantics.md](./runtime-semantics.md)；标准库所有权表见 [stdlib.md](./stdlib.md)。
>
> 状态：Z1 规范、Z2 `zxfmt` 注释排版规则、Z3 `tools/zxdoc` MVP 与 Z4 `std/` `///` doctest 均已完成；Z5（`zynx-lsp`）为远期规划。

## 1. 注释语法层级（4 类固定契约）

| 语法 | 定位 | 作用范围 | 是否进入文档提取 |
| --- | --- | --- | --- |
| `// ...` | 普通行注释 | 解释**为什么（Why）**而非是什么（What）、行内尾注 | 否（`zxfmt` 作为 trivia 保留） |
| `/* ... */` | 块注释 | 大段推导、布局图、屏蔽代码；**已支持任意深度嵌套**（未闭合报 `E0002`） | 否（`zxfmt` 作为 trivia 保留） |
| `/// ...` / `/** ... */` | 外部文档注释 | 紧贴 `fn` / `class` / `struct` / `enum` / `interface` / 字段 / 常量**上方**，中间不得有空行（支持单行/多行 `/** ... */`，自动剥离每行前导 `* `） | **是** |
| `//! ...` | 模块级文档注释 | 写在 `.zx` 文件**最顶部**（仅允许前置空白行或 UTF-8 BOM） | **是** |

### 歧义与解析规则

1. `////` 及以上（4 个或更多连续斜杠）视为普通分隔线注释，不作为文档注释提取。
2. `/*** ... ***/` 及以上（3 个或更多连续 `*`）及空 `/**/` 视为普通分隔/块注释，不作为文档注释提取。
3. `///` 或 `/** ... */` 与目标声明之间出现空行，或文件末尾悬空且下方无声明时，`zxdoc --check` 将报告悬空文档警告。
4. `//!` 出现在首个非注释 token 之后时，`zxdoc --check` 将报告位置警告。
5. 共享词法器 `lib/zynx_syntax/lexer.zx` 已以无损 `TRIVIA_LINE_COMMENT` / `TRIVIA_BLOCK_COMMENT` 保留上述全部注释文本，**无需修改词法器与 `stage0` 编译器**。

## 2. 语言约定

- **`std/` 与 `compiler_zx/` 源码内的 `//!` / `///` 正文与小节标题统一使用英文**（与 [Agent.md](../Agent.md) 一致，也便于 `zxdoc` 稳定识别小节标题）。
- **禁止在同一篇文档中混写中英文正文与标题**（代码围栏、标识符、路径、命令参数、错误码与协议专有名词除外）。
- **`docs/` 目录下所有文档统一使用纯中文**；面向外部用户的双语文档拆分为 `*.md`（纯中文）与 `*.en.md`（纯英文），如 `README.md`/`README.en.md`、`TRADEMARK.md`/`TRADEMARK.en.md`。
- `bootstrap/README.md`、`bootstrap/seed-compat/v0/README.md`、`CHANGELOG.md` 与 `.agents/skills/` 保持纯英文（不混写）；**`zxdoc` 导出的 API 文档外壳标题与导航统一使用英文**。

## 3. 结构化文档注释小节

`///` 内部使用轻量 Markdown，不使用 XML/Javadoc。小节使用英文一级标题，按需填写：

| 小节标题 | 用途 | 何时必填 |
| --- | --- | --- |
| `# Parameters` | 参数单位、范围、借用或转移语义 | 名称无法自解释时 |
| `# Returns` | 返回值契约、失败哨兵或所有权 | 名称/类型无法自解释时 |
| `# Traps` | 会触发退出码 `101`（越界/除零/`INT_MIN/-1`）、`panic`（退出码 `1`）或空解包的边界 | 存在运行时陷阱时 |
| `# Safety` | 裸指针 `*T`、未检查下标、手动 `free`/`delete`、`--unchecked` 或生命周期前提 | 涉及不安全操作或悬垂风险的 `pub` API **必填** |
| `# Ownership` | 堆所有权、`str_free` / RAII 释放责任 | 返回或消费堆所有权资源的 API **必填** |
| `# ABI` | `@extern("c")` / `@extern("native")` 的目标平台与调用约定 | 外部绑定函数 **必填** |
| `# Example` | 可编译的 ```` ```zynx ```` 示例，由 `zxtest` doctest 提取验证 | 推荐 |

### 正例（当前版本可直接编译）

```zynx
//! Typed heap allocation helpers for raw contiguous buffers.

/// Allocates contiguous storage for `count` values of type `T`.
///
/// # Parameters
/// - `count`: number of elements; callers must ensure `count * sizeof(T)` does not overflow.
///
/// # Ownership
/// - Returns heap storage owned by the caller; release with `free(ptr as *u8)`.
///
/// # Safety
/// - Contents are unspecified on macOS and must be initialized before reading.
/// - Pointer indexing (`ptr[i]`) is unchecked at runtime.
///
/// # Example
/// ```zynx
/// import "std/core/mem";
/// *int buf = allocArray<int>(4);
/// buf[0] = 42;
/// free(buf as *u8);
/// ```
fn allocArray<T>(int count) => *T {
    // Compute byte size from compile-time `sizeof(T)` so callers avoid manual casts.
    return alloc(count * sizeof(T)) as *T;
}
```

### 反例

```zynx
// BAD: uses non-existent syntax (`Arena::new`, `align_of`), blank line splits doc from decl,
// bare `TODO` without phase tag, and repeats the function name without adding contract info.
/// Allocates memory.

fn allocBad(int n) => *u8 {
    // TODO: fix alignment later
    return alloc(n);
}
```

## 4. 工程标记注释

在 `compiler_zx/`、`std/`、`lib/`、`tools/` 与 `tests/` 中统一使用 4 个大写前缀：

| 标记 | 规则 |
| --- | --- |
| `// SAFETY: ...` | 每个裸指针解引用、`@extern` 调用封装、手动 `delete`/`free` 或依赖 `--unchecked` 假设之处，说明为何安全。 |
| `// BOOTSTRAP: ...` | 仅用于 `compiler_zx/` 及被其导入的 `std/` 文件，说明某写法为何刻意避开新语法以兼容 `bootstrap/bootstrap.lock` 锁定的 `stage0`。 |
| `// TODO(phase-X): ...` | **禁止裸 `TODO`。** 仅允许带路线图阶段/任务标签的过渡标记（如 `TODO(phase-B)`），由 `zxdoc --check-markers` 校验标签存在于路线图中，且**该阶段验收关闭时对应标签必须清零**。 |
| `// FIXME(tag): ...` | **禁止裸 `FIXME`。** 同上，必须带任务标签并在对应修复关闭前清零。 |

## 5. 工具链现状与配合路线（Z1–Z5）

| 阶段 | 内容 | 状态 / 说明 |
| --- | --- | --- |
| **Z1** | 本文档 `docs/comments.md` + `Agent.md` 引用与 `TODO` 规则修订 | 已完成 |
| **Z2** | `zxfmt` 注释排版规则 | **已完成**。已修正 `tools/zxfmt/main.zx` 行注释后的单个 `\n` 误插入空行问题，加入“`//` 后统一保留单空格（分隔线 `////`/`//---`/`//===` 与末尾为 `;`/`{`/`}` 的注释代码除外）”与“`///` 与声明间无空行”两条规则，并通过 `zxfmt --verify` 与自举检查。 |
| **Z3** | `tools/zxdoc` MVP | **已完成**。新增 `lib/zynx_syntax/docscan.zx` 轻量声明扫描器与 `tools/zxdoc/{zxdoc.zm,main.zx}`，支持 `-o <out_dir> [--format md\|txt\|html] [--all]` 导出确定性 API 文档、`--symbol <name>`（别名 `--fn`）按函数/符号名（含 `Type::member` / `Type.member`）提取注释内容输出到 stdout、`--check`、`--deny-missing` 与 `--check-markers`。 |
| **Z4** | `zxtest` `///` doctest | **已完成**。已扩展 `tools/zxtest/main.zx` 扫描 `std/` 下各分类模块中 `///` 的 ```` ```zynx ```` 围栏（支持 `zynx,ignore`、`zynx,no_run`、`zynx,compile_fail`），无 `fn main` 时自动包裹为可编译程序。 |
| **Z5** | `zynx-lsp` 悬停提示与警告 | 远期，直接复用 `lib/zynx_syntax/docscan.zx`。 |

### 与 Phase A–E 的完成定义

- Phase A–E 中**新增的每个 `pub` API** 必须配有 `///` 文档注释；涉及裸指针、堆所有权或外部绑定的必须包含 `# Safety` / `# Ownership` / `# ABI` 对应小节。
- 既有 `std/` 与 `compiler_zx/` 不做一次性全量回填；按模块在改动时顺带补齐。每次修改 `std/` 都会改变 `bootstrap/bootstrap.lock` 中的 `std_hash`，应成批提交并统一更新锁文件。
