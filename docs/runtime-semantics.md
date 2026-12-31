# Zynx 运行时安全语义（v0.7.0）

本规范描述原生目标（`windows-x64`、`linux-x64`、`linux-arm64`、`macos-arm64`、`linux-x86`、`windows-x86`、`linux-arm`、`windows-arm`）与 WebAssembly 目标（`wasm32-browser`、`wasm32-wasi`）上的运行时行为。WASM 上安全陷阱通过 `__zx_panic_loc` 向 stderr 输出诊断并以退出码 `101` 结束（浏览器宿主通过 `ZynxExit` 异常展开调用栈并保留退出码）。实现位于 `compiler_zx/native/codegen_*.zx` 及对应运行时。

## 1. 默认启用的运行时检查

除非构建时传入 `--unchecked`，原生后端会为以下操作生成确定性检查：

| 操作 | 触发条件 | 运行时行为 |
| --- | --- | --- |
| 切片下标 `s[i]`（`[]T`） | `i < 0` 或 `i >= s.len`（按无符号比较） | 向 stderr 写 `panic: index out of bounds at <rel-file>:<line>`，退出码 `101` |
| 字符串下标 `s[i]`（`str`） | `i < 0` 或 `i >= s.len` | 向 stderr 写 `panic: index out of bounds at <rel-file>:<line>`，退出码 `101` |
| 指针下标 `p[i]`（`*T`） | **不检查** | 直接做地址运算 `p + i * sizeof(T)`（C 语义） |
| 整数除法 `a / b`、`a /= b` | `b == 0` | 向 stderr 写 `panic: division by zero at <rel-file>:<line>`，退出码 `101` |
| 整数取余 `a % b`、`a %= b` | `b == 0` | 向 stderr 写 `panic: division by zero at <rel-file>:<line>`，退出码 `101` |
| `INT_MIN / -1`、`INT_MIN % -1` | `a == -9223372036854775808 && b == -1` | 向 stderr 写 `panic: integer overflow at <rel-file>:<line>`，退出码 `101` |
| 解包断言 `expr!!`（`*T` / `[]T`） | `null` | 向 stderr 写 `panic: unwrap on null pointer or slice at <rel-file>:<line>`，退出码 `101` |
| 解包断言 `expr!!`（`Option<T>`） | `None` | 向 stderr 写 `panic: unwrap on None at <rel-file>:<line>`，退出码 `101` |

上表是编译器自动生成的**安全陷阱**：写 stderr 后直接以 `101` 退出，不经过语言层。

## 2. 算术语义

- 有符号 64 位 `int` 的 `+`、`-`、`*` 与移位采用二进制补码回绕语义，不生成溢出陷阱。
- `u8` 算术回绕并截断到 8 位（模 256）。
- 定宽整数（`i8`/`i16`/`i32`/`u16`/`u32`/`u64`）与单精度浮点（`f32`）按对应位宽读写与转换；`f32` 运算按单精度值加载/提升后计算。
- 除法/取余仅对除零与 `INT_MIN / -1` 做检查。需要可恢复的错误处理时使用 `Result<T, E>` + `try`。

> `std/math/math` 已提供 `INT_MIN` / `INT_MAX`、`checkedAdd` / `checkedSub` / `checkedMul` / `checkedDiv` / `checkedRem` / `checkedNeg` / `checkedAbs`、`divCeil` / `checkedDivCeil` 与 `divFloor` / `checkedDivFloor`（返回 `Option<int>`），可将溢出、除零与 `INT_MIN / -1` 边界转为可恢复值；`std/core/mem` 与 `std/core/arena` 中的分配器在尺寸溢出时统一返回 `null`。

## 3. panic、陷阱与清理

- 编译器生成的运行时安全陷阱：写 `panic: <reason> at <rel-file>:<line>\n` 到 stderr，立即以退出码 **`101`** 结束进程。
  - **路径确定性**：`<rel-file>` 使用规范化相对路径（`std/<rel>`、相对项目根 `zynx.zm` / 入口目录、`<dep_alias>/<rel>`，或无法剥离时退化为 basename），统一 `/` 分隔符，**绝不写入构建机绝对路径**。
  - **可选回溯**：设置环境变量 `ZYNX_BACKTRACE=1`（或 `full`）时，沿 x64 `RBP` / ARM64 `X29` 帧指针链输出最多 32 帧十六进制返回地址（`  #<n>: 0x<hex>`，含对齐/单调性/16 MiB 跨度保护），不内嵌函数名表（符号化交给 `zxdb`）。
- 标准库 `std/sys/os::panic(str)`：写 `panic: <msg>\n` 到 stderr，立即以退出码 **`1`** 结束进程。
- 标准库 `std/sys/os::panicCode(str code, str msg)`：写 `error[<code>]: <msg>\n` 到 stderr，立即以退出码 **`1`** 结束进程。
- 以上机制都**不进行栈展开**，不会执行 `defer` 块或 `~Class()` 析构函数。需要按 LIFO 清理的可恢复错误请使用 `Result<T, E>` + `try` 或 `try { ... }` 块表达式（沿普通 `return` 路径执行 `defer`/RAII）。
- `--strict` 下使用 `!!` 发出警告 `W0204`，可在确定安全边界的顶层函数标注函数级 `@allow("unwrap")` 豁免（闭包继承外层函数豁免）。
- 编译期 `delete` 保守 `may-be-freed` 检查（Phase G，v0.2.3 扩展跨分支合并）：在直线路径及 `if`/`else`/`match` 可达分支合并后，对同一局部类指针符号重复 `delete` 报 `E0244`，`delete` 后继续解引用/访问字段/下标报 `E0245`。该检查不追踪指针别名，不是完整所有权/借用分析。
- 逃逸 `this` 捕获检查：当闭包捕获裸 `this` 并逃逸出当前方法（返回、赋给字段/下标/全局/外层变量、存入复合字面量，或经局部闭包变量、`match`/聚合体/`as` 包装转出）时，早期 `v0.2.3` 发出警告 `W0202`，`v0.6.1` 系列已升级为硬错误 **`E0254`**，防止栈对象销毁后调用闭包引发未定义行为。
- 类构造函数与析构函数末尾的 `if`/`match` 尾表达式在 x64 与 ARM64 双后端均保证执行（回归测试见 `tests/cases/010_dtor_tail_if.zx`）。
- 上述退出码与 `docs/design.md` 的 CLI 退出码（`0`/`1`/`2`/`3`）是不同层次的概念：`1` 是程序失败、`2` 是用法错误、`3` 是文件 I/O 失败、`101` 是运行时安全陷阱。

## 4. `--unchecked` 模式

`zynxc build --unchecked ...` 关闭切片/字符串越界检查以及除零、`INT_MIN / -1` 检查，可用于已人工验证热循环的基准测试。它会影响生成的可执行文件，不只影响编译阶段。

- `zynxc run` 当前不接受 `--unchecked`（也不接受 `--strict`）；`run` 的编译始终使用默认安全检查。
- 指针下标、悬垂指针、未初始化内存等问题在任何模式下都不会被检查。

## 5. `compiler_zx/` 的模块依赖

Zynx 禁止循环 import（`E0107`）。`compiler_zx/` 的模块依赖必须保持 DAG：`core` → `diag` → 共享词法/`ast` → `parser` → `sema` → `module` → `native/*` → `main`。共享的 AST、类型与符号 arena 放在 `ast.zx` / `sema.zx` 中，下游只引用上游，不反向导入。
