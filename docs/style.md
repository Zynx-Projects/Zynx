# Zynx 命名与代码风格规范

> 权威文档：本文定义 Zynx 新增代码的命名、原语封装与风格自由红线。注释与文档注释规则见 [comments.md](./comments.md)；文法与关键字见 [grammar.md](./grammar.md)；标准库所有权与平台契约见 [stdlib.md](./stdlib.md)。
>
> 状态：自 2026-12-21 起对**新增代码**生效；**风格为约定与可选 lint，永不作为编译错误。**

## 1. 命名约定

| 对象 | 风格 | 示例 | 说明 |
| --- | --- | --- | --- |
| 局部变量、函数参数、结构体/类字段 | `camelCase` | `byteCount`, `readyFlag` | 小驼峰 |
| 函数、方法 | `camelCase` | `readText`, `allocArray` | 与变量统一 |
| 常量（全局 `val`、整数/枚举常量值） | `UPPER_SNAKE` | `OS_WINDOWS`, `MAX_RETRY` | 全大写下划线 |
| `class` / `interface` | `PascalCase` | `StringBuilder`, `TcpStream` | 首字母大写驼峰 |
| `struct` / `enum` / 枚举变体 | `PascalCase` | `Matrix`, `IoError::NotFound` | 与现有 `Option::Some` 一致 |
| 泛型类型形参 | 单大写字母或短 `PascalCase` | `T`, `K`, `V`, `Elem` | — |
| 文件 / 模块名 | `snake_case` | `std/arena`, `lib/zynx_syntax` | 沿用现有仓库约定 |
| 错误码 / 诊断消息 | `E0xxx` / `E1XXX` / `EUXXX` | `E0202`, `EU0A3` | 英文消息，见 [design.md](./design.md) |

标识符、诊断消息与 `std/` / `compiler_zx/` 代码注释统一使用英文。文档**禁止在同一篇中混写中英文正文与标题**：`docs/` 统一使用纯中文，双语文档拆分为 `*.md`（中文）与 `*.en.md`（英文），详见 [comments.md](./comments.md)。

## 2. 既有代码迁移策略

现有 `std/` 与 `compiler_zx/` 中大量使用 `snake_case`（如 `read_file`、`atomic_add`、`str_free`），且受两项约束：

1. `bootstrap/bootstrap.lock` 中的 `std_hash` 锁定整个 `std/` 目录；
2. `compiler_zx/` 源码必须始终能被 `stage0` 编译。

因此采用渐进迁移，不做一次性破坏性重命名：

- **新增代码**：按本文 §1 命名。
- **既有 `std/` API**：新 `camelCase` API 并存新增，旧 `snake_case` API 保留为薄转发兼容包装并标记弃用，跨一个 `stage0` 轮换周期后再评估移除。
- **`compiler_zx/` 既有源码**：暂不批量改名，避免与 `stage0` 轮换及功能开发混淆。
- **检查方式**：后续可在 `zxfmt` 提供可选的 `--check-naming`（默认关闭、仅输出警告、不影响退出码）。**不新增 `E0xxx` 编译错误强制命名。**

## 3. 原语封装分层（降低开发复杂度）

常用底层操作组合频繁且容易出错（例如 `try_read_file` + 判断 + `str_free`、`alloc` + 手算 `n * sizeof(T)` + 强转）。`std/` 按三层组织，上层只依赖下层，下层始终保留可用：

```text
L0  编译器内置原生原语（@extern("native")，约 40 个）
 └─ L1  薄封装（std/sys* / 现有低级函数）：与原语一一对应，不改语义
     └─ L2  组合便利函数（std/*）：一个函数完成一件常见事，错误统一 Result<T, E>，所有权由 RAII 类型管理
```

封装规则：

1. 一个 L2 函数只解决一个高频任务；可恢复错误返回 `Result<T, E>`，堆资源返回 RAII 类而非要求调用方手动 `str_free` / `free`。
2. **禁止隐藏或删除 L0/L1**：需要精确控制或偏 C 式写法的开发者可以直接调用 `alloc` / `free` / `realloc_bytes`。
3. 每个 L2 函数在文档注释（`///`）或 [stdlib.md](./stdlib.md) 中说明底层组合了哪些原语、谁负责释放。
4. 不引入隐式堆分配或新增关键字。

## 4. C 式编写自由（设计红线）

Zynx 允许开发者以贴近 C 的方式编程，也允许不遵循 §1 命名规范的代码正常通过编译。后续语言特性、标准库与工具链演进**不得削弱**以下能力：

| 能力 | 现状 | 红线 |
| --- | --- | --- |
| 裸指针、`*T` 算术与无界检查下标 | 已支持 | 不强制替换为安全容器或插入运行时检查 |
| `goto` 与标签 | 已支持 | 保留；仅维持现有作用域/`defer` 合法性规则 |
| 隐式变量声明 | 默认允许（`--strict` 才报 `E0243`） | 保持默认允许 |
| 位运算、复合赋值、`++`/`--` | 已支持 | 保持 |
| `--unchecked` 关闭运行时安全检查 | 已支持 | 保持 |
| `sizeof`、显式强转 `as` | 已支持 | 保持 |
| 自由命名 / 紧凑排版 | 允许编译 | 风格违规只作可选 lint 警告，永不报错 |

注：本仓库**不提供**源码混淆工具（如 `zxobf`）；上述红线仅确保编译器本身不因风格问题拒绝合法程序。
