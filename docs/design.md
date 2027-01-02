# Zynx 架构与设计（v0.7.1）

本文件描述当前主仓库（纯 Zynx 实现，`compiler_zx/` + `lib/` + `std/` + `tools/`）的编译管线、模块划分、原生后端、错误码和验证策略。

权威文档分工：

| 主题 | 权威文档 |
| --- | --- |
| 语法、关键字、优先级 | [grammar.md](./grammar.md) |
| `std/` 查找、`.zm` 清单、`std_hash` | [module-loader.md](./module-loader.md) |
| 标准库 API、所有权、平台差异 | [stdlib.md](./stdlib.md) |
| 运行时检查、陷阱与 `--unchecked` | [runtime-semantics.md](./runtime-semantics.md) |
| 命名、原语封装与 C 式写法红线 | [style.md](./style.md) |
| 注释规范与 `zxdoc` 规划 | [comments.md](./comments.md) |
| ABI、对象模型、泛型布局 | [adr-abi-v2.md](./adr-abi-v2.md)（当前生效）、[adr-abi-v1.md](./adr-abi-v1.md)、[adr-object-model.md](./adr-object-model.md)、[adr-generic-types.md](./adr-generic-types.md) |

原 Rust 种子编译器（`bootstrap_rs/`）、C99 后端（`codegen_c.rs`、`runtime/zynx_rt.h`）及早期 C99 阶段脚本（原 `scripts/bootstrap.{sh,ps1}`，已从主仓库移除）均已移至独立归档仓库 [`Zynx-Seed`](https://github.com/Zynx-Projects/Seed.git)。当前主仓库没有 Rust/C 实现。

## 1. 编译管线

```text
zynxc (compiler_zx/main.zx)
  ├─ CLI 参数解析、目标校验、输出路径
  ├─ module.zx + import_plan.zx：入口 (.zx/.zm)、最近 zynx.zm、三阶段非递归导入规划（Scan -> Optimize -> Materialize）与 ZXA1 内存归档
  │    └─ parser.zx → ast.zx，词法由 lib/zynx_syntax/lexer.zx 提供（含 TK_ASM_BODY）
  ├─ async_lower.zx：上下文 async fn / .await 状态机降级
  ├─ sema.zx：类型检查、单态化、重载/变参/any、OOP、defer 清理计划、@asm 架构与符号校验
  ├─ opt.zx：-O1/-O2/-O3 优化管线（对含 ST_ASM 函数整体跳过）
  ├─ zir.zx：可选 ZIR 块参数 SSA（--zir / --emit=zir；含 ST_ASM 函数回退直降）
  └─ native/*：
       ├─ layout.zx                          类型大小/对齐/字段偏移
       ├─ inline_asm_{x64,arm64,x86,arm32,thumb2}.zx  1:1 无优化 @asm 汇编检查与机器码生成
       ├─ codegen_x64.zx + runtime_x64.zx           x86-64 公共原语（搭配 runtime_linux_x64.zx / runtime_windows_x64.zx）
       ├─ codegen_arm64.zx + runtime_arm64.zx       ARM64 公共原语（搭配 runtime_macos_arm64.zx / runtime_linux_arm64.zx）
       ├─ runtime_macos_arm64.zx / runtime_linux_arm64.zx  ARM64 系统运行时
       ├─ runtime_linux_x64.zx / runtime_windows_x64.zx    x86-64 系统运行时
       ├─ binfmt.zx                          PE32+ / ELF64 / PE32 / ELF32 封装
       ├─ macho.zx + sha256.zx               Mach-O + ad-hoc 签名
       ├─ obj_writer.zx / linker.zx / dynlib.zx  对象、静态/动态库、链接
       ├─ dwarf.zx                           DWARF v4
       ├─ ast_bin.zx                         ZXI1 显式接口表与 ZXB1 优化预编译二进制 AST 序列化
       └─ zp.zx                              8 段式 ZPX1 原生包（含非关键 TLV ZXD1 依赖元数据 + ZHF1 范式哈夫曼压缩 + ZXC1 三重 SHA-256 与 RS-GF256 1%–10% 恢复记录 + ZPE1 结尾声明）
```

模块 loader 通过 `import_plan.zx` 以三阶段非递归流程（`Scan -> Optimize -> Materialize`）展开依赖：阶段 1 迭代扫描 `.zx` 头部、`.zm` 与 `.zp` Header/`ZXD1`（不建 AST、不解压正文）；阶段 2 做去重、Zero-AST 环检测、冲突检测与默认保守伞模块裁剪（可执行产物；`--no-import-opt` 可关闭）；阶段 3 按拓扑序每个规范节点仅解析一次并原地压缩 `g_items`，`import` 项不进入语义分析。随后 `sema_analyze()` 在全程序上运行，`main.zx` 再按目标分派到对应后端与封装器。

支持的默认 64 位目标固定为四个：`windows-x64`（PE32+）、`linux-x64`（静态 ELF64，`EM_X86_64`）、`linux-arm64`（静态 ELF64，`EM_AARCH64`，`p_align = 0x10000`）、`macos-arm64`（Mach-O）。新增目标见 [adr-wasm.md](./adr-wasm.md) 与 [adr-32bit.md](./adr-32bit.md)：`wasm32-browser`（别名 `wasm32`/`wasm`）、`wasm32-wasi`（别名 `wasi`）、`linux-x86`、`windows-x86`、`linux-arm`、`windows-arm`。其它主机/目标组合必须显式传 `--target`；`run` 仅运行本机（或兼容宿主，如 WOW64 / Node WASM）目标。

## 2. 源位置、诊断与错误码

### 2.1 诊断格式

```text
error[E0202]: type mismatch in 'x': expected 'int', found 'str'
  --> tests/bad.zx:2:9
   |     int x = "text";
   |         ^
  help: change the value type or add an explicit 'as <type>' cast

error: aborting due to 1 error
```

- 格式固定为 `error[E0xxx]: message`（`warning[W0xxx]: message`），位于当前目录下时 `-->` 输出相对路径（统一 `/` 分隔）；无颜色、无时间戳。
- 默认附加源码行与 `^`（`tab` 按 4 空格展开，超长行以出错列为中心截取）；关联位置以 `note:` 逐段展示，单条诊断最多展示 **10 行**代码片段；默认附 1 行 `help:` 修正建议（调用点无上下文建议时自动回退至 `explain.zx` 默认建议）。
- 传入 `--diag=short` 关闭源码片段、关联 `note:`、回退 `help:` 与汇总行（保持紧凑 2 行输出）。
- `zynxc explain <code>` 打印任意诊断码的 `title` / `cause` / `fix` / `e.g.` 说明。
- 诊断码是稳定契约；新增诊断必须选同分区未占用的码，并同步本表、`compiler_zx/explain.zx` 与负例测试。
- 词法/语法错误在首个错误处停止；Sema 可报告多个错误（按 `(code, file, line, col)` 去重，并抑制 `TY_ERROR` 级联）。退出码约定见 §5。

### 2.2 当前错误码表

词法（`lib/zynx_syntax/lexer.zx`）：

| 码 | 含义 |
| --- | --- |
| `E0001` | 非法字符 |
| `E0002` | 未闭合块注释 |
| `E0003` | 未闭合字符串 / raw 字符串 / `\u{...}` 或普通字符串内换行 |
| `E0004` | 非法转义（含 `\xNN`、`\uXXXX`、`\u{...}`、代理项或超范围码点、raw 字符串超 255 个 `#`） |
| `E0005` | 非法整数字面量（如非法十六进制） |

语法与模块（`compiler_zx/parser.zx`、`module.zx`、`native/zp.zx`）：

| 码 | 含义 |
| --- | --- |
| `E0100` | 期望某个 token 或声明格式错误 |
| `E0101` | 期望标识符 |
| `E0102` | 期望类型 |
| `E0103` | 期望表达式 |
| `E0104` | 期望模式 |
| `E0105` | 块 / 结构体 / 枚举 / 类 / 接口 / match 中意外 EOF |
| `E0106` | 非法函数 / Lambda 体 |
| `E0107` | 模块/清单：缺失或循环 import、重复或非法模块别名（含 `as std`）、未知清单指令、`.zm` 语法错误、找不到 `std/` 等 |
| `E0108` | `.zp` 包损坏、截断、magic 错误或不支持的 ABI 版本 |

语义（`compiler_zx/sema.zx`）：

| 码 | 含义 |
| --- | --- |
| `E0200` | 未声明的变量、函数、类型；`printf` 未导入 `std/io/console`；在表达式/类型限定位置使用目录前缀 `std::X`（`import std::...;` 路径语法允许） |
| `E0201` | 同作用域重名声明、重复标签/本地变量 |
| `E0202` | 类型不兼容、运算符/字面量非法、`printf` 格式串错误等 |
| `E0203` | `null`、`[]` 或无上下文 `try` 块缺少显式类型上下文 |
| `E0204` | 向 `val` 赋值或 `++`/`--` |
| `E0205` | `++`/`--` 需要可变左值；类外使用 `this` |
| `E0206` | 非法调用、实参数量不匹配、`printf` 占位符缺参、跨模块无限定调用歧义（提示 `alias::name`）等 |
| `E0207` | 未知字段 / 属性 / 非法的成员访问 |
| `E0208` | 不可索引类型或非法下标 |
| `E0210` | 结构体字面量非法（字段缺失/重复/未知） |
| `E0211` | 枚举构造非法（变体未知、载荷数量错误） |
| `E0212` | 非法类型位置、空结构体/枚举、按值递归环、继承环等 |
| `E0213` | `match` 不穷尽或模式与 scrutinee 不匹配 |
| `E0214` | 循环外 `break`/`continue`、非法 `goto` 目标 |
| `E0215` | 多返回值解构非法 |
| `E0216` | 不支持的 `@extern`/`@export` ABI 或签名（含泛型/变参） |
| `E0217` | Lambda 捕获检查 / 闭包不能转换为裸函数指针 |
| `E0218` | 非法 `defer` 位置或非调用表达式；`goto` 跨越 `defer` 注册点 |
| `E0220` | 缺少 `fn main` 或 `main` 签名非法 |
| `E0222` | 递归调用仍处于返回类型推断中的函数 |
| `E0225` | `@export("c")` 函数含非 FFI-safe 类型 / 泛型 / 变参 |
| `E0230` | 对象切片：派生类值赋给基类值变量 |
| `E0231` | 泛型方法不能 `virtual`/`override` |
| `E0232` | 访问不可见的 `private`/`protected` 成员 |
| `E0233` | `override` 非虚方法或签名不匹配 |
| `E0234` | 类未实现接口要求的方法 |
| `E0240` | `try` 出现在非 `Result<_, E>` 返回函数中（且不在 `try` 块内） |
| `E0241` | `try` 操作数不是 `Result<T, E>` |
| `E0242` | `try` 的错误类型与外层函数或 `try` 块不匹配 |
| `E0243` | `--strict` 下出现隐式变量声明（附拼写建议） |
| `E0244` | 同一控制流直线路径内重复 `delete` 同一类指针（Phase G） |
| `E0245` | 同一控制流直线路径内 `delete` 后解引用/访问字段（Phase G） |
| `E0246` | 调用因 `@dep` 缺失（或 `zynx.lock` 哈希校验未通过）而不可用的函数，或 `main` 不可用 |
| `E0247` | `@bind("pkg")` 指定包存在同名函数但无匹配签名的重载（绝不回退本地或其它 import） |
| `E0248` | 按值拷贝或捕获带析构函数的类型（未标注 `@allow("copy")`；已由 `W0205` 升级为默认错误） |
| `E0249` | 泛型 `where` 约束不满足、未知类型参数或未知约束名 |
| `E0250` | 非法 `async`/`await` 用法（`async fn main`、泛型 `async fn`、`await` 位于 `async fn` 外或非直接调用位置、`defer` 位于分支/循环内等） |
| `E0251` | 非法 `@asm` 架构声明（缺失或非 `"x64"`/`"arm64"`/`"x86"`/`"arm"`）或跨架构编译（如 `"x64"` 编译到 `arm64`/`x86`、`"x86"` 编译到 `x64`、`"arm"` 编译到 `arm64`、同单元混写多种架构） |
| `E0252` | use-after-move（move-only 局部变量移动或 `dropInPlace` 后再用，或在循环内移动外层变量） |
| `E0253` | 返回局部栈变量/值参地址（含值字段/值数组索引、`if`/`match` 分支尾、1 跳局部别名与 `async fn` 内 `&local`） |
| `E0254` | 逃逸闭包捕获裸 `this`（含 `match`/聚合体/`as` 包装；已由 `W0202` 升级为硬错误） |

原生后端与链接（`compiler_zx/native/*`）：

| 码 | 含义 |
| --- | --- |
| `E0400` | 输入对象文件格式非法（ELF64/COFF/Mach-O） |
| `E0401` | 原生后端不支持的构造或外部符号、未解析符号、找不到库 |
| `E0402` | 原生后端内部不变量（未绑定标签、ARM64 分支超范围等） |
| `E0410` | 重复强符号 |
| `E0411` | 内联汇编检查器错误（未知助记符/伪指令、非法寄存器或未解析符号、操作数/位宽/寻址组合非法、立即数超范围、重复/未定义局部标签、后端架构断言不匹配） |
| `E0412` | 目标不支持的构造或选项（如 WASM 上的 `goto`、`--zir`、`-g`、`--emit=obj`、`--lib=static|dynamic`，以及 32 位目标首版的 `--emit=obj`、`--lib=static|dynamic`） |
| `E0413` | `@extern("wasm")` 或 `@export("wasm")` 签名含无法映射到 WASM 值类型的参数或返回值 |
| `E0414` | WASM 导入或导出名重复，或导入模块名非法 |
| `E0415` | WASM 内存参数非法（如栈大于初始内存、总容量超出 4 GiB） |
| `E0416` | 对象或静态数据超出 32 位目标寻址限制（4 GiB） |

> 当前编译器**不会**发出 `E0006`、`E0007`、`E0109`、`E0300`、`E0301`、`E0403` 等历史文档中出现过的码；C99 后端的 `E03xx` 属于归档仓库。若需要这些错误应新增实现并分配正式码，而不是把它写进文档。

### 2.3 三段制错误码与警告码规划（`E0XXX` / `E1XXX` / `EUXXX` 与 `W0XXX` / `W1XXX` / `WUXXX`）

| 前缀 | 进制 | 定位 | CLI 默认退出码 | 状态 |
| --- | --- | --- | --- | --- |
| `E0XXX` | 十进制 | `zynxc` 编译器诊断（词法/语法/语义/原生后端） | `1`（参数/不支持目标为 `2`） | 已实施；`E0001`–`E0410` 冻结不重编号，Phase G 新增 `E0244`/`E0245`，内联汇编新增 `E0411` |
| `E1XXX` | 十进制 | 新增环境及系统引发诊断（找不到 `std/`、`std_hash` 不匹配、子进程启动失败、编译期 OOM、文件 I/O 等） | 文件 I/O 为 `3`，其余默认 `1` | 规划中；仅用于新增诊断，不迁移既有 `E0xxx` |
| `EUXXX` | 十六进制（`EU` + 3 位大写十六进制） | 用户自定义诊断（如 `EU0A3`，可用 `0x000`–`0xFFF`） | 编译期 `1`；运行时由 `panicCode` 决定 | **已实施**：编译期 `@error("EU0A3", "message");` 与运行时 `std/sys/os::panicCode` |
| `W0XXX` | 十进制 | `zynxc` 编译器警告（与 `E0xxx` 分区一致，如 `W01xx` 加载/路径警告、`W02xx` 语义警告） | 不影响退出码（`0`） | **已实施**：`W0108`、`W0201`–`W0205`（见下表） |
| `W1XXX` | 十进制 | 新增环境及系统引发警告 | 不影响退出码（`0`） | 规划中；仅用于新增警告 |
| `WUXXX` | 十六进制（`WU` + 3 位大写十六进制） | 用户自定义警告（`WU000`–`WUFFF`） | 不影响退出码（`0`） | 规划中（对齐 `EUXXX` 规则） |

`E2XXX`–`E9XXX` 与 `W2XXX`–`W9XXX` 保留不分配。所有诊断保持 `error[CODE]: message` / `warning[CODE]: message` 输出格式且编码不得复用。

当前警告码表：

| 码 | 含义 |
| --- | --- |
| `W0108` | 使用已分类迁移的旧扁平标准库路径（如 `import "std/mem";`、`import "mem";` 或 `@bind("std/math")`）时发出 `W0108` 弃用警告，并自动解析至对应 `std/<category>/<mod>.zx` 规范模块（仅对非 `std/` 用户源码发出；`std/` 内部来源豁免） |
| `W0201` | `printf` 在未使用 `%` 格式说明符的前提下混用 `{name}` 与 `{}`（推荐统一使用 `{name}`） |
| `W0202` | （已于 `v0.6.1` 系列升级为硬错误 `E0254`，不再作为警告发出） |
| `W0203` | 无 `@bind`（且非 `@bind("local")`）时，本地顶层定义遮蔽了已直接 import 的同名声明 |
| `W0204` | `--strict` 下使用后缀 `!!`（且所在顶层函数未标注 `@allow("unwrap")`） |
| `W0205` | （已于本分支升级为默认错误 `E0248`，不再默认作为警告发出） |

## 3. 前端

### 3.1 词法与 CST

- `lib/zynx_syntax/lexer.zx` 是编译器与 `zxfmt` 共用的唯一词法器；`lib/zynx_syntax/cst.zx` 为其无损 CST/trivia 支持。
- 43 个关键字（28 个基础 + 15 个 OOP/链接/错误传播），清单见 [grammar.md](./grammar.md)。
- 字符串 UTF-8；`\xNN` 在字符串中保持既有 Latin-1 到 UTF-8 字节编码；普通字符串支持 `\uXXXX`（4 位十六进制）与 `\u{H...}`（1–6 位十六进制）Unicode 标量转义（拒绝代理项 `U+D800..U+DFFF` 与 `> U+10FFFF`，报 `E0004`；未闭合 `\u{...}` 报 `E0003`）；支持 Rust 风格跨行 raw 字符串 `r"..."`、`r#"..."#`、`r##"..."##`（最多 255 个 `#`，内部不做转义，准确更新 `line`/`col`，未闭合报 `E0003`，`r` 仍为合法普通标识符）；单字节字符字面量 `'a'`（默认 `u8`，仅 ASCII + `\xHH` + 控制转义，不接入 `\u`）；排除 `br"..."`/`rb"..."` 字节串与 `"""..."""` 三引号；支持 `0x`/`0b`/`0o` 整数与直接书写 `-9223372036854775808`；嵌套块注释。
- CLI 在读取入口文件时剥离 UTF-8 BOM；库级 lexer 不处理 BOM。
- `compiler_zx/lexer.zx` 只是共享 lexer 的编译器侧封装（转换为 `Token` 数组）。

### 3.2 Parser 与 AST

- 手写递归下降 + Pratt 表达式解析，不使用 parser generator。
- AST 类型、表达式、语句存于全局 arena（`ast.zx`），用整数索引引用；Sema 把符号/类型/决议写回节点与侧表。
- parser 不做语义决议：隐式声明仍是 `Assign`，Lambda 不提升，`ptr.field` 自动解引用留给 Sema。
- 歧义策略（结构体字面量、Lambda vs 括号、返回类型 vs 体箭头、泛型 `>>` 拆分）详见 [grammar.md](./grammar.md#7-歧义消解)。
- `parse_append_items()` 供模块 loader 追加多个文件；成功结果进入同一全局 AST。

### 3.3 语义分析

- 负责：作用域/隐式声明、类型推断、`val` 不可变、空值规则、结构体/枚举/元组/切片、`match` 穷尽性、Lambda 捕获检查、泛型函数与泛型数据类型单态化、重载、变长参数、`any` 装箱、`printf` 插值、class/interface/vtable、`try` 与 `defer`/RAII 清理计划。
- Sema 在 arena 节点（`ExprNode`、`StmtNode` 等）与平行的全局侧表上运行；例如类型、符号、字段访问、调用目标、单态化实例、清理计划等。
- 名字查找使用开放寻址哈希索引（如 `g_item_ht`、`g_fn_ht`）时，索引只用于查找；**所有遍历仍按数组/注册顺序**，保证确定性。
- 入口检查：可执行文件必须有唯一 `fn main() => int | void | Result<int, E>`；`--lib=*` / `--emit=obj` 时可无 `main`。
- 修改语言语义前先更新 [grammar.md](./grammar.md)、[runtime-semantics.md](./runtime-semantics.md) 与相应测试。

### 3.4 模块与清单

标准库查找、`std` 指令、`dep` 别名、相对 import、`.zp` 包查找与循环检测的**唯一规范**是 [module-loader.md](./module-loader.md)。本文件不复述优先级，以免出现第二份会漂移的列表。

## 4. 原生后端

### 4.1 代码生成与调用约定

- 两个 64 位原生后端与新目标共用按 `g_ptr_size`（`4` 或 `8`）参数化的 `layout.zx`：64 位平台（`g_ptr_size = 8`）`int`/`float`/指针 8 字节、`u8`/`bool` 1 字节、`str` 16 字节、`[]T` 24 字节（ptr/len/cap）、`any` 24 字节、裸 `fn` 8 字节、捕获 `Fn` 16 字节；32 位与 `wasm32` 平台（`g_ptr_size = 4`）指针与裸 `fn` 为 4 字节、`Fn`/`interface` 为 8 字节，同时保持 `int`/`float` 8 字节及 `str`/`[]T`/`any` 尺寸偏移不变（详见 [adr-32bit.md](./adr-32bit.md) 与 [adr-wasm.md](./adr-wasm.md)）。
- `codegen_x64.zx`（`windows-x64`/`linux-x64`）与 `codegen_arm64.zx`（`macos-arm64`/`linux-arm64`）采用寄存器传递的 **内部 ABI v2**（见 [adr-abi-v2.md](./adr-abi-v2.md)）：ARM64 使用 `X0..X7`/`D0..D7`/`S0..S7`、`X8` `sret`、`X0`/`D0`/`S0` 返回；`linux-x64` 对齐 SysV AMD64（`RDI..R9`/`XMM0..XMM7`、`RDI` `sret`）；`windows-x64` 对齐 Win64（位置槽 `RCX/XMM0..R9/XMM3`、`RCX` `sret`、32 字节影子空间）。聚合参数（`>8B`）内联走栈，捕获闭包 `env_ptr` 尾随以兼容裸 `fn` 转换。两个后端均包含面向内层标量循环的寄存器提升（mini-LSRA：x86-64 GPR `RBX`/`R12`–`R15`/`R8`–`R11`、XMM `XMM4`–`XMM15`、SIB `[base + idx*8]` 与直连 SSE2 `movsd`；ARM64 `X19`–`X28`、`D8`–`D15` 与缩放 `[base, idx, LSL #3]`；`-O2+` 支持 ARM64 4×8 NEON `2d` matmul 分块与 2× AXPY 向量化；`-g` 调试模式自动回退以保证单步行号准确）。
- ARM64 / x86-64 编译选项：
  - `--page-size 4096|16384|65536`：控制 `linux-arm64` ELF64 `PT_LOAD` 对齐（默认 `65536`）。
  - `--fp-contract=off|fast`：默认 `off`（严格 IEEE-754 `fmul`+`fadd` / `fmul.2d`+`fadd.2d`）；`fast` 允许生成 `fmadd` / `fmla.2d` 融合乘加。
  - `--target-cpu generic|apple-m1..m4|neoverse-n1|neoverse-n2` 与 `--target-feature +/-lse,+/-crc,+/-sha2`：控制目标微架构与可选 LSE 原子指令（默认通用基线不假设 LSE）。
- 显式优化等级 `-O0` / `-O1` / `-O2`（`-O` 别名）/ `-O3`（默认**永久关闭**为 `-O0`，`-g` 自动降级为 `-O0`；库输出默认保留全部 `pub` 符号）：
  - `-O0`（默认）：跳过 `opt.zx`、汇编生成层窥孔、比较分支融合、扩展 LSRA 与叶子函数寄存器分配；仅保留基础无调用/无分支标量 `while` mini-LSRA（`-g` 下禁用）。
  - `-O1`：`opt.zx` 单轮常量折叠/代数化简/布尔短路/常量 `if`/`while`/无 `defer`/`goto` 块终止后截断 + `x64_asm.zx`/`arm64_asm.zx` 汇编生成层窥孔（冗余 `mov`/`fmov`/`add r,0`、fallthrough 跳转、相邻栈槽 `store; load`、x64 最短 `imm8`）+ 整数比较直连分支融合。
  - `-O` / `-O2`：在 `-O1` 基础上执行目标检查折叠（非包模式下将 `os_id()`/`arch_id()` 折叠为目标常量）与前置不可变标量常量传播（便于裁剪死目标分支）、最多 2 轮收敛折叠 + 纯引用计数死代码消除（未使用纯局部 `let`/纯表达式语句；不重复执行折叠）+ 仅限可执行产物的不可达函数裁剪（`g_fn_live`，未引用的 `@export("c")` 也会被裁剪，库产物仍保留全部 `pub` 符号）+ 扩展 `for`/简单 `if`/非变参标量调用 mini-LSRA 与纯 `TY_INT` 叶子函数寄存器提升。
  - `-O3`：在 `-O2` 基础上增加安全的单表达式纯整数/布尔叶子函数内联（最多 4 参数 / 16 节点 / 总克隆预算 4096 节点，禁用 `/` 与 `%`，最多 2 轮增量包装链再发现）、epoch 戳记 O(1) 索引的不可变局部标量常量传播（含全部定宽整数、`bool` 及原样复制 `sval` 的 `EX_FLOAT`/`f32` 字面量；禁止浮点算术折叠与代数化简；`TY_U64` 保守跳过高位有符号敏感运算），配合每函数 flag 缓存与最多 6 轮不动点迭代并在收敛后执行纯 DCE 与函数裁剪。
  - 通用 IR/SSA 规划见 [adr-zir-optimizer.md](./adr-zir-optimizer.md)（作为独立 Draft/WIP 里程碑在 Phase 1–3 稳定后推进）。
- `runtime_x64.zx` / `runtime_arm64.zx` 存放对应架构的公共原语与机器码桩，OS 专属实现按 `runtime_<os>_<arch>.zx` 拆分（`runtime_macos_arm64.zx`、`runtime_linux_arm64.zx`、`runtime_linux_x64.zx`、`runtime_windows_x64.zx`），实现 `_start`/入口封装、内存、文件、目录、进程、时间、线程、原子与安全陷阱桩；ARM64 按调用类别（`ART_CAT_*`）裁剪未用运行时桩以缩减最小可执行体积。当前有约 40 个 `@extern("native")` 原语（`print`/`eprint`/`read_byte`、`alloc`/`free`、文件/目录、`run_cmd`、`clock_monotonic_ns`、`thread_*`、`atomic_*` 等）；`println`/`printf`/`input`/`panic` 等高层函数全部在纯 Zynx `std/` 中。
- 运行时检查（`--unchecked` 可关闭）：切片/字符串越界、除零/取余零、`INT_MIN / -1` 触发安全陷阱，写 stderr 并以 **101** 退出。`std/sys/os::panic` 是库函数，以 1 退出。细节见 [runtime-semantics.md](./runtime-semantics.md)。
- Windows 只通过 IAT 调用 `kernel32.dll`；Linux 直接用 `syscall`；macOS 通过 `libSystem.B.dylib` 绑定系统接口。**不调用外部 cc/as/ld/codesign**。

### 4.2 二进制封装、对象与库

- `binfmt.zx`：PE32+（`TimeDateStamp` 默认写入当前 Unix 墙钟秒数，传入 `--reproducible` 后为 `0`；校验和为 `0` 对普通 exe/dll 合规；启用 `DYNAMIC_BASE | HIGH_ENTROPY_VA` ASLR 并生成 `.reloc` 节；全零 `.data` 段以未初始化 BSS `0xC0000080` 输出且 `raw_size = 0`）与 ELF64 静态可执行封装（含 `PT_GNU_STACK` 非可执行栈段，`XELF_TEXT_FILE_OFF = 0x200`）；`xpe_emit` 与 `xelf_emit` 均调用 `xin_gc_rodata()` 回收未引用的 `.rodata`；`macho.zx` + `sha256.zx`：16 KiB 页对齐 Mach-O、`LC_DYLD_CHAINED_FIXUPS` 与确定性 ad-hoc `LC_CODE_SIGNATURE`。
- 纯 Zynx 格式校验器 [lib/zynx_binfmt/verify.zx](../lib/zynx_binfmt/verify.zx)（零 Python、零第三方依赖、独立于 `compiler_zx/` 与已弃用 `std/crypto`）对 ELF64/PE32+/COFF/Mach-O（含 `LC_CODE_SIGNATURE` 逐页 SHA-256 重算）/静态归档/`.zp`（含 `ZPX1`、`ZXA1` 归档、防 Zip-Slip、符号链接拒绝与 `CHECKSUMS` 逐项重算）做严格结构、W^X、`PT_GNU_STACK`、ASLR/`.reloc` 与 SHA-256 校验，已直接接入 `zxtest --binfmt-verify`、`zxtest --verify-binfmt` 与 `bootstrap_selfhosted.{sh,ps1}`（含临时 `zxpkg pack` + `.zp` 冒烟门禁）。`scripts/verify_binfmt.py` 仅作为可选的独立跨语言 CI 对照脚本保留。
- `obj_writer.zx`：生成 COFF/ELF64/Mach-O 目标文件；`linker.zx`：合并对象与静态库、解析符号、报 `E0400`/`E0401`/`E0410`；`dynlib.zx`：动态库封装。
- `--lib=static` 产出 `.a`/`.lib` archive，`--lib=dynamic`（别名 `--lib=shared`）产出 `.so`/`.dylib`/`.dll`，`--emit=obj` 产出 `.o`/`.obj`。
- `--lib=zp` / `--emit=zp` 执行完整流水线：`解析/async_lower/sema → opt.zx 包级优化（默认 -O2，prune_fns=false，禁跨包/std 内联）→ ZXI1 显式接口表 + ZXB1 预编译优化 AST + 非关键 Header Ext TLV ZXD1（tag = 1 依赖元数据，可选 --with-source 附带 ZXA1 源码分块）→ lib/zynx_compress/huffman.zx（ZHF1 范式哈夫曼树压缩）→ lib/zynx_compress/rs.zx（ZXC1 三重 SHA-256 + RS-GF256 1%–10% 交错恢复记录，默认 5%，--recovery 1..10）→ 28B 定长 ZPE1 文件结尾声明`。所有 `std/*` 视为工具链隐式依赖，不打入 `.zp`。加载时直接将 `ZXB1` 注入 AST arena（跳过词法/语法分析）；旧未压缩 `.zp` 直接报 `E0108`。`dynlib`/`linker` 当前未实现 COMDAT/弱符号去重，重复强符号会报 `E0410`。
- 包查找顺序、依赖别名等见 [module-loader.md](./module-loader.md)。

### 4.3 调试、分析与打包

- `-g`/`--debug` 生成 DWARF v4（`dwarf.zx`）；`zxdb` 只依赖标准 DWARF 与 `lib/zynx_binfmt` 读取器。
- `--profile <trace>` 写出 `ZPROF1` 追踪；`zxprof` 的 `chrome`/`flamegraph`/`summary` 消费该格式。
- `zxpkg` 是随主安装包分发的**离线本地 `.zp` 库包工具**（仅支持 `lib`，不含任何网络功能），提供 `pack`（复用 `zynxc build --lib=zp`，透传 `-L <dir>`/`-O0..O3`/`--with-source`/`--recovery 1..10`）、`install` / `import <file.zp> [--project|--user|--global|--scope <s>] [--sha256 <hex>] [--auto-repair] [--no-deps-check]`（三层级安装，默认基于 `ZXD1`/SemVer 2.0 范围校验完整性并在必选依赖缺失/冲突时回滚阻断，可选 `@dep`/`@bind` 仅警告；纯 `ZXB1` 包原子存入 `<scope>/<name>/<name>.zp` 不落盘明文 `.zx`；含 `ZXA1` 源码包在项目/用户/全局三层均解包、防路径穿越、拒绝 `0xA000` 符号链接并核验 `CHECKSUMS`；项目层维护 `zynx.zm` + `zynx.lock`，用户/全局层维护 `registry.lock`）、`uninstall <name>`（提示反向依赖）、`deps [<name|file.zp>] [--tree|--optimize|--json|--include-std|--no-system-pkgs|--strict|--check]`（依赖图完整性、环/冲突检测与最小导入建议，老包回退 `ZXB1`/`ZXA1`）、`inspect <file.zp>`（无需解压数据段即读取 `ZXI1` 接口表、`ZXD1` 依赖与恢复参数）、`repair <damaged.zp> [-o <out.zp>]`（利用交错 `RS-GF256` 恢复记录修复并复核 `integrity_sha256`）、`verify [--no-deps-check] [--strict]` 与 `list`（均支持 `--project`/`--user`/`--global`/`--all`），同时保留 `init`/`build`/`lock` 本地增量缓存命令。锁文件写入端采用 TOML `ZYNXLOCK2`（`lock_version = 2` + `[[package]]`），读取端与 `compiler_zx/module.zx` 均兼容旧行式 `ZYNXLOCK1`/`ZYNXLOCK2`（`dep:<alias>=<sha256>`，复用 `compiler_zx/native/sha256.zx`）。
- `zynxc build/run --no-dep-lock` 仅用于开发调试：跳过 `@dep` 的 `zynx.lock` 哈希校验时每次构建必向 stderr 打印警告，严禁进入 CI 默认配置或发布构建。
- `zxfmt` 支持多路径输入与 `--recursive`（`-r`）目录递归（跳过符号链接）。
- `zxfmt` 使用共享 CST，提供 `--check`/`--write`/`--verify`（lossless、幂等、注释保留）。

## 5. CLI 与退出码

```text
zynxc lex     <file.zx>
zynxc parse   <file.zx>
zynxc explain <code>
zynxc build   [--std-dir <dir>] [--target <name>] [--diag=short] [--no-import-opt] [--import-plan] ... <file.zx|file.zm> [-o <out>]
zynxc run     [--std-dir <dir>] [--target <name>] [--diag=short] ... <file.zx|file.zm> [-- <args...>]
zynxc --help | --version
```

- 完整目标列表（10 个）：`windows-x64`、`linux-x64`、`linux-arm64`、`macos-arm64`、`linux-x86`、`windows-x86`、`linux-arm`、`windows-arm`、`wasm32-browser`、`wasm32-wasi`（详细选项见 `zynxc build --help` / `zynxc run --help`）。
- 源码参数必须带 `.zx` 或 `.zm` 后缀；不带后缀且未知的词元报 `error: unknown command '<arg>'`，退出码 `2`。
- 配套工具（`zxfmt`、`zxdoc`、`zxdb`、`zxprof`、`zxpkg`、`zxtest`）统一使用 `<tool>: error: <msg>` 前缀。
- `build` 的 `--strict` 禁止隐式变量声明（`E0243`）；`--unchecked` 关闭运行时安全检查。`run` 当前不接受这两个选项，始终使用默认启用检查的编译。
- `run` 只执行本机目标；它把产物写到当前目录的临时文件（`_zynxc_run_tmp` / `.exe`）、运行后删除，并**将 `--` 之后的参数转发给用户程序**（POSIX 下不含特殊字符的简单路径直接免引号传递给 `xrt_run_cmd`）。
- `--emit=obj`、`--lib=*` 构建允许没有 `main`；普通可执行构建必须有 `main`。
- 退出码：

| 码 | 含义 |
| --- | --- |
| `0` | 成功 |
| `1` | 词法、语法、模块、语义或代码生成诊断错误 |
| `2` | CLI 用法错误，或不支持的主机/目标组合 |
| `3` | 输入读取或输出写入失败 |

## 6. 确定性与自举

- 生成物不写入随机数、进程 id 或绝对路径；ELF/段布局固定，Mach-O 签名确定性生成；PE32+/COFF 的 `TimeDateStamp` 默认写入当前 Unix 墙钟秒数，传入 `--reproducible` 时归零以保证字节一致的可复现输出（`obj_writer.zx`、`dynlib.zx`、`binfmt.zx` 共用 `g_cli_pe_timestamp`）。
- 所有 AST/诊断/生成顺序按源码顺序或显式稳定排序；不得依赖哈希遍历顺序。
- 自举由 `scripts/bootstrap_selfhosted.{sh,ps1}` 从 `bootstrap/stage0/` 锁定的信任锚开始：`stage0 → zynxc_1 → zynxc_2 → zynxc_3`，校验 `sha256(zynxc_2) == sha256(zynxc_3)`、`std_hash` 与全部工具验收后再发布 `target/bootstrap-native/`；失败不会覆盖上一版。脚本会清空编译器阶段的 `PATH`。
- `bootstrap/bootstrap.lock` 固定 `stage0_version`（当前 `0.2.2`，`e48e999` 轮换）、`source_commit`、三平台 stage0 二进制哈希与 `std_hash`；若与本文不一致，以 `bootstrap/bootstrap.lock` 与 `bootstrap/README.md` 为准。信任边界见 [module-loader.md](./module-loader.md)。
- 可选 DDC：`ZYNX_SEED_DIR=../Zynx-Seed bash scripts/ddc_check.sh` 用归档 Rust 种子作为独立链重编并对比 stage2 哈希。主仓库不是 Cargo workspace。
- 历史 C99 后端/`bootstrap_native` 的 Rust 种子分支不再作为当前构建路径维护；旧文档中的 `E03xx`、`E0403` 等已退役或未实现码不再有效。

## 7. 测试与质量门禁

主验证入口是 `bash scripts/bootstrap_selfhosted.sh`，它构建并运行纯 Zynx 工具链：

- `zxtest`（`tools/zxtest`）：扫描 `tests/cases/` 正例、`tests/invalid/` 与 `tests/differential/invalid/` 负例、`tests/differential/positive/` 差分正例；校验词法/语法扫描、跨目标确定性（PE/ELF/Mach-O 两次构建）、以及 `README.md`、`README.en.md` 中所有 `zynx` 代码块能否编译；`--fixed-point` 额外校验三阶段固定点。
- `zxfmt --verify/--check`：验证 CST 无损、格式化幂等与注释保留。
- `zxdb inspect/symbols/addr2line/run`：在 Mach-O、ELF64 与 DWARF-in-PE 上做端到端检查。
- `zxprof chrome/flamegraph/summary`：从真实 `--profile` trace 生成三种输出。
- `zxpkg pack/install/import/uninstall/deps/inspect/verify/list` 与 `init/build/lock`：离线 `.zp`（含 `ZXD1`）确定性打包、依赖完整性校验与缺依赖回滚、原子导入校验、增量缓存命中与双格式 lockfile 校验。
- 归档种子的对照在 `Zynx-Seed` 进行；`scripts/ddc_check.sh` 提供跨链复核。

`docs/performance.md` 中的性能数字是带日期的历史测量，不是 CI 阈值。

## 8. 非目标与已知限制

- `std/net/net` 已在三平台提供可用 TCP/UDP 与二层原语（线程每连接）：Windows x64 动态加载 `ws2_32.dll`、Linux x64 / ARM64 静态 ELF64 经 `linux_syscall6` 直连内核 syscall、macOS ARM64 动态解析 `libSystem`。原最小 HTTP/1.1 请求行解析已迁出至独立包 `zx-http`；`std/sys/ffi::dl_open` 在 Linux 静态 ELF64 上仍返回 `null`。
- Phase B–G 已落地：定宽整数 `i8`/`i16`/`i32`/`u16`/`u32`/`u64`、`f32`（以及 `i64`/`f64` 别名，语义层内建解析、不新增保留字）、`@repr(C)` 解析、行内 `@extern("c") link "lib" fn ...;`、默认/命名参数、`this` 扩展函数、`val (a, b) = ...;`、后缀 `!!`、`@error("EUXXX", "msg");`、类构造/析构 `tail_expr` 修复、`win_tramp` 栈对齐修复、`codegen` O(1) 脏列表重置优化、以及 `E0244`/`E0245` 保守 `delete` 诊断（`v0.2.3` 起增强为跨 `if`/`else`/`match` 分支的 `may-be-freed` 合并检查，并加入逃逸 `this` 捕获告警 `W0202`——后续已于 `v0.6.1` 系列升级为硬错误 `E0254`——与 Linux `mmap` OOM 统一返回 `null`）。
- 限制保留：`compiler_zx/native/binfmt.zx` 直接 PE32+ 可执行文件生成仍仅硬编码导入 `kernel32.dll`（外部 DLL 通过 `std/sys/ffi` 动态加载）；`layout.zx` 对所有结构体按自然对齐布局，但 `xl_is_aggregate` 仍将所有结构体按内存槽/`sret` 传递而非 Win64/SysV 小结构体寄存器传参。
- 只有 Windows x64、Linux x64、Linux ARM64、macOS ARM64 有默认构建目标；其它目标需要显式 `--target`，`run` 仅本机。
- 无异常/栈展开：运行时陷阱与 `panic` 不执行 `defer`/析构；可恢复错误用 `Result<T, E>` + `try`。
- 已有可选标量 `ZIR` 原型（`--zir` / `--emit=zir`，见 [adr-zir-optimizer.md](./adr-zir-optimizer.md)），但尚无聚合体 IR/SSA 优化器、完整 C ABI FFI 与跨平台峰值内存基线；直接 `@extern("c")` 的边界细节见 ADR 与文法，改动前先确认实现。
- 语法歧义按 [grammar.md](./grammar.md) 的规则消解；复杂表达式建议加括号或用块体。
- 新增语言特性必须先改文法与设计文档、补测试，并遵守 [Agent.md](../Agent.md) 的 Stage0 纪律。

## 9. 历史

- 初始版本先有 Rust 宿主编译器（`bootstrap_rs/`，仅用标准库、禁用 unsafe）与 C99 后端；随后以 Zynx 重写为 `compiler_zx/` 并完成三阶段不动点。
- 早期历史中的 `v0.2`–`v0.5` 里程碑（原生后端、自举、模块系统、控制流/UTF-8、去 Rust 化）曾合并归档于 `v0.1.0` 基线；对应历史文档已归档到 `.agents/docs/`，与当前 `v0.7.1` 发布线不同。
- 需要审计旧实现时请访问 [`Zynx-Seed`](https://github.com/Zynx-Projects/Seed.git)；历史上跟踪的 C99 错误码/阶段编号不属于当前错误码表。
