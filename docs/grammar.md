# Zynx v0.7.1 形式文法

> 状态：已由自举 `compiler_zx/` 与工具共享库 `lib/zynx_syntax/` 实现，涵盖核心语法、§10 的面向对象/闭包/链接/泛型类型/`try` 错误传播/`--strict` 约束，以及 §10.5 的 Phase B/C 定宽类型、属性诊断、默认/命名参数、扩展函数、解构声明与 `!!` 解包。

## 1. 词法

### 1.1 源文件与空白

- 源文件是 UTF-8 文本。CLI 读取时可剥离 UTF-8 BOM；库级 `lex` 不处理 BOM。
- 单行注释：`//` 到行尾。
- 块注释：`/* ... */`，支持任意深度嵌套；未闭合是词法错误。
- 空白：Unicode `is_whitespace()`；CRLF 视为换行。
- 标识符：ASCII `[A-Za-z_][A-Za-z0-9_]*`。不支持 Unicode 标识符。
- 单个源文件最大 4 GiB（span 使用 `u32` 字节偏移）。

### 1.2 关键字（43 个保留字，全部已在 v0.1.0 实现）

核心基础关键字（28 个）：

```text
import  fn      struct  enum    match   defer   return
if      else    loop    while   for     goto    break   continue
val     true    false   null    as      sizeof
int     u8      float   bool    str     void    any
```

面向对象、链接与错误传播关键字（15 个）：

```text
class       interface   pub         private     protected
virtual     override    static      this        super
new         delete      is          link        try
```

编译器不内置 `print` / `println` 等 I/O 关键字；所有 I/O、控制台交互、文件系统、内存与进程函数均由外置纯 Zynx 标准库（`std/`）通过 `import` 按需提供。`extern` / `export` / `repr` / `error` **不是**关键字：`@extern("c")`、`@export("c")`、`@repr(C)`、`@error("EU0A3", "...")` 由 `@`、标识符和括号组成。`i8` / `i16` / `i32` / `i64` / `u16` / `u32` / `u64` / `f32` / `f64` 也不是保留字，而是在语义层内建解析的定宽数值类型（`i64` 映射为 `int`，`f64` 映射为 `float`）。`Fn` 在词法上为 `TK_IDENT`，在类型位置由解析器识别为捕获闭包类型 `Fn(...) => R`。

### 1.3 字面量

| 类别 | 规则 |
| --- | --- |
| 整数 | 十进制、`0x`/`0X` 十六进制、`0b`/`0B` 二进制、`0o`/`0O` 八进制；允许 `_` 分隔；`0x`/`0b`/`0o` 支持 64 位位模式，十进制支持 `0 ..= 9223372036854775807` 以及一元负号折叠的 `INT_MIN`（`-9223372036854775808`）。 |
| 字符 | 单引号单字节字符字面量（如 `'a'`、`'\n'`、`'\x41'`）；默认类型 `u8`，整数期望类型上下文允许推断；禁止空字符 `''`、多字符 `'ab'` 与非 ASCII 多字节字符（不做 Unicode `'\u{...}'`）。 |
| 浮点 | 十进制小数（`1.5`）或指数（`1e9`、`1.5e-3`）；小数点后必须紧跟数字。必须有限。 |
| 字符串 | 双引号；支持 `\\`、`\"`、`\'`、`\n`、`\r`、`\t`、`\0`、`\xNN`、`\uXXXX`、`\u{H...}`（1–6 位十六进制，拒绝代理项与 `> U+10FFFF`），禁止裸换行；另支持 Rust 风格跨行 raw 字符串 `r"..."` / `r#"..."#` / `r##"..."##`（最多 255 个 `#`，内部不解析转义）。 |
| 布尔 / 空 | `true`、`false`、`null`，均为关键字。 |

- `\xNN` 在字符串中生成 Unicode 标量 U+00NN 再按 UTF-8 编码（`str.len` 是字节长度）；在字符字面量中生成单字节值 `0x00..=0xFF`（默认 `u8`；`i8` 上下文校验 `<= 127`）。
- `\uXXXX` 与 `\u{H...}` 仅在双引号字符串 `"..."` 内生效，编码为合法 UTF-8 字节；单引号字符字面量 `'...'` 保持单字节 `u8` 契约，不接入 `\u`。
- 排除 `br"..."`/`rb"..."` 字节串与 `"""..."""` 三引号；`r` 仅在紧跟 `"` 或 `#`（无空白）时作为 raw 字符串前缀，仍是合法标识符。
- `-9223372036854775808` 可直接书写（含 `match` 模式），由解析器直接折叠；裸正十进制 `9223372036854775808` 报 `E0005`。

### 1.4 符号

```text
(  )  {  }  [  ]  ,  ;  .  ...  :  ::  =>  @
+  -  ++  --  *  /  %  ~  &  |  ^  <<  >>
=  ==  !=  <  <=  >  >=  &&  ||  !
+=  -=  *=  /=  %=  &=  |=  ^=  <<=  >>=
```

- `...` 用于函数最后一个可变参数（`...Type name`）。
- `:`（结构体字段/字面量/继承）、`::`（枚举构造/静态成员）与 `@`（属性标记如 `@extern` / `@export` / `@repr`）均作为独立 token。
- 最长匹配优先，例如 `=>` 优先于 `=`，`==` 优先于 `=`，`<<=` / `>>=` 优先于 `<<` / `>>`。
- 嵌套泛型参数列表中的 `>>`（如 `Option<Option<int>>`）在类型/泛型实参解析上下文自动拆分为两个 `>`。

## 2. 顶层

```ebnf
Program        := TopLevelItem* EOF
TopLevelItem   := ImportDecl
                | LinkDecl
                | ErrorAttrDecl
                | ExternFnDecl
                | ExportFnDecl
                | FnDecl
                | StructDecl
                | EnumDecl
                | ClassDecl
                | InterfaceDecl
                | GlobalVarDecl

Vis            := "pub" | "private" | "protected"
ImportDecl     := "import" ( STRING ImportTail? | ImportTree ) ";"
ImportTail     := "as" ( IDENT | "{" ImportItem ( "," ImportItem )* ","? "}" )
ImportTree     := IdentPath ( "::" "{" ImportItem ( "," ImportItem )* ","? "}" | ImportTail )?
ImportItem     := ImportTree
IdentPath      := IDENT ( "::" IDENT )*
LinkDecl       := "link" STRING ";"
ErrorAttrDecl  := "@" "error" "(" STRING "," STRING ")" ";"
ExternFnDecl   := "@" "extern" "(" STRING ")" ( "link" STRING )? "fn" IDENT
                  "(" ParamList? ")" ( "=>" Type )? ";"
ExportFnDecl   := "@" "export" "(" STRING ")" "pub" FnDecl
FnAttr          := "@" "dep" "(" STRING ")"
                | "@" "bind" "(" STRING ")"
                | "@" "allow" "(" "unwrap" ")"
FnDecl         := FnAttr* Vis? "fn" IDENT TypeParams? "(" ParamList? ")"
                  ( "=>" Type ( Block | "=>" Expr ";" )
                  | Block
                  | "=>" Expr ";" )

TypeParams     := "<" IDENT ("," IDENT)* ">"
ParamList      := Param ("," Param)*
Param          := "..."? "this"? Type IDENT ("=" Expr)?

GlobalVarDecl  := Vis? "val" Type IDENT "=" Expr ";"
                | Vis? "val" IDENT "=" Expr ";"
                | Vis? Type IDENT "=" Expr ";"

FieldDecl      := Type IDENT ";"
StructDecl     := ( "@" "repr" "(" "C" ")" )? Vis? "struct" IDENT TypeParams?
                  "{" FieldDecl* "}"
EnumDecl       := Vis? "enum" IDENT TypeParams? "{" (EnumVariant ",")* EnumVariant? "}"
EnumVariant    := IDENT ("(" Type ")")?

ClassDecl      := Vis? "class" IDENT TypeParams?
                  ( ":" Type ( "," Type )* )?
                  "{" ClassMember* "}"
ClassMember    := Vis? "static"? ( FieldDeclInit | MethodDecl )
                | Vis? IDENT "(" ParamList? ")" ( ":" "super" "(" ArgList? ")" )? Block
                | Vis? "~" IDENT "(" ")" Block
FieldDeclInit  := "val"? Type IDENT ( "=" Expr )? ";"
MethodDecl     := Vis? ( "virtual" | "override" )? "fn" IDENT TypeParams?
                  "(" ParamList? ")" ( "=>" Type ( Block | "=>" Expr ";" )
                  | Block
                  | "=>" Expr ";" )

InterfaceDecl  := Vis? "interface" IDENT ( ":" Type ( "," Type )* )?
                  "{" InterfaceMethod* "}"
InterfaceMethod := "fn" IDENT "(" ParamList? ")" ( "=>" Type )? ";"
```

说明：

- `@extern` 的字符串支持 `"native"`（绑定至编译器内置的零外部工具链原生机器码运行时桩，供 `std/` 各分类模块使用；macOS 侧通过 `libSystem` 绑定系统接口）与 `"c"`（保留用于 C ABI FFI 兼容）。
- 具名函数与 Lambda 均可省略返回类型 `=> Type`：
  - `fn f() { ... }` / `fn f() => expr;` / `(int x) => expr` / `(int x) { ... }` 由语义阶段根据函数体按需推断返回类型（无返回值时为 `void`）；
  - `@extern("native") fn foo();` 省略返回类型时默认为 `void`。
- 泛型函数 `fn f<T, U>(T a, U b) ...` 仅支持普通 `fn`，调用时支持类型实参推断或显式 `f<int, str>(...)`，编译期按实参类型单态化。
- 同名顶层 `fn` / `@extern fn` 允许函数重载，前提是参数个数或参数类型列表互不相同。
- 仅函数最后一个形参可使用 `...Type name` 声明可变参数：函数体内 `name` 的类型为 `[]Type`，调用点尾部 0 个或多个实参自动打包为切片；配合 `any`（`...any`）支持异构可变参数。
- 具名函数可用块体，或 `=> Expr ;` 单表达式简写；后者隐式返回。
- 结构体至少需要一个字段，枚举至少需要一个变体。这是 Sema 约束，不是语法约束。
- 全局初始化器限制为常量表达式。
- 多文件模块导入与模块限定名：
  - `import` 支持 **Rust 风格路径分组** 与 **C 风格引号** 双语法（零新关键字，保持 43 个保留字）：
    - Rust 风格：`import std::{math, sys::os, text::string, time};`、`import std::io::console;`、`import std::math as m;`（展开为标准 `IT_IMPORT`；空分组 `{}` 与分组别名均报 `E0100`）；
    - C 风格引号：`import "./clock_face";`（相对本地文件）、`import "zx-ui";`（`.zp` 库名，不做 `_` ↔ `-` 文件名模糊猜测）；
    - 目录聚合与选择性导入：`import "std/core";` / `import std::core;` 读取 `std/core/mod.zm` 自动导入全部子模块并透传子模块别名（如 `mem::`、`result::`、`rand::`）；`import "std/core" as {mem, result};`（支持叶子 `as`）不读取 `mod.zm`，仅在 `std/core/` 下按需导入指定子模块。
    - 省略 `as` 时默认别名为路径最后一段（去掉 `.zx`/`.zm`/`.zp` 后缀；`foo/mod.zm` 取父目录名 `foo`），并将 `-` 规范为 `_`（如 `"zx-ui"` 自动得别名 `zx_ui`）。同一模块内两个不同目标共享同一别名报 `E0107`。
  - 默认隐式 Prelude：加载入口模块前（若 `std/` 可达且未传 `--no-prelude` 或 `ZYNX_NO_PRELUDE=1`）自动载入 `std/core/mem`、`std/core/option`、`std/core/result`；用户同名定义静默优先（不发出 `W0203`），显式导入自动去重。
  - 模块限定访问复用 `::`：`alias::fn(args...)`、`alias::fn<T...>(args...)`、`alias::GLOBAL`、`alias::Class(...)`，以及类型注解位置 `alias::Type` / `alias::Type<T...>`；同模块内的 `enum`/`class` 优先于同名模块别名。
  - `std` 是目录前缀而非模块：禁止 `import "..." as std;`（`E0107`）与表达式/类型限定位置的 `std::X`（`E0200`；`import std::...;` 路径导入语法本身合法）；应写 `math::floor`、`mem::alloc` 等模块别名。
  - Sema 符号表以 `(module_id, name)` 为键，**重载集仅在同一模块内成立**。无限定调用/类型优先解析 `@bind(...)` 与当前模块；若当前模块无定义，则仅在可见模块中唯一时可用，跨模块重名时报错（调用报 `E0206`，符号/类型报 `E0200`/`E0210`/`E0211`）并提示两种 `alias::name` 限定写法或 `@bind(...)`。
  - `import "std/io/console";` 的标准库加载优先级（5 级确定性查找，**不搜索源码祖先目录**）、分类目录旧路径发出 `W0108` 弃用警告规则及 `std_hash` 信任边界详见唯一权威规范 [module-loader.md](./module-loader.md)；
  - `import "./helper";`（可省略 `.zx`）按当前文件相对路径加载：先查 `<path>.zx`，不存在再查 `<path>/mod.zm`（或显式 `.zm`）；`zynx.zm` 可通过 `dep <alias> "<dir>";` 映射本地包前缀。

## 3. 类型

```ebnf
Type       := "int" | "u8" | "float" | "bool" | "str" | "void" | "any"
            | IDENT ( "::" IDENT )? ( "<" TypeList ">" )?
            | "*" Type
            | "[" "]" Type
            | "fn"? "(" TypeList? ")" "=>" Type
            | "Fn" "(" TypeList? ")" "=>" Type
            | "(" Type "," Type ("," Type)* ")"
TypeList   := Type ("," Type)*
```

语义：

- `int` → 64 位有符号整数，`u8` → 8 位无符号字节，`float` → 64 位 IEEE-754 浮点，`bool` → 布尔，`str` → `{ *u8 ptr, int len }`，`any` → 运行时带标签通用值（支持 `int`/`u8`/`float`/`bool`/`str` 自动装箱与 `match` 类型解包）。
- 语义层内建定宽数值类型（非保留字）：`i8`（1B）、`i16`/`u16`（2B）、`i32`/`u32`（4B）、`u64`（8B）、`f32`（4B IEEE-754 单精度）；`i64` 为 `int` 别名，`f64` 为 `float` 别名。字面量按目标类型做范围校验（超范围报 `E0202`）。
- `*T` 是指针；`[]T` 是动态切片（指针 + 长度 + 容量）。
- `fn(T1, T2) => R`（以及兼容写法 `(T1, T2) => R`）是 8 字节无捕获函数指针类型；`Fn(T1, T2) => R` 是 16 字节捕获闭包胖指针 `{ fn_ptr, env_ptr }`。
- `(T1, T2)` 是元组类型，用于函数返回类型与解构接收。
- `IDENT<T1, ...>` 是泛型 `struct`/`enum`/`class` 的单态化实例化类型（如 `Option<int>`、`Result<int, IoError>`、`Vec<str>`、`Option<Option<int>>`）。
- `[]*Node` 解析为 `[](*Node)`；`**u8` 解析为 `*(*u8)`。
- 具名类型 `IDENT` 必须解析到已声明的 `struct`、`enum`、`class`、`interface` 或当前泛型作用域内的类型形参。

## 4. 块与语句

```ebnf
Block          := "{" Stmt* Expr? "}"

Stmt           := Block
                | LoopStmt
                | WhileStmt
                | ForCStmt
                | ForRangeStmt
                | LabelStmt
                | GotoStmt
                | DeferStmt
                | ReturnStmt
                | "break" ";"
                | "continue" ";"
                | DeleteStmt
                | AsmStmt
                | LetStmt
                | MultiAssignStmt
                | AssignStmt
                | ExprStmt

LoopStmt       := "loop" Block
WhileStmt      := "while" Expr Block
ForCStmt       := "for" "("? ForInit? ";" Expr? ";" ForStep? ")"? Block
ForInit        := LetStmtNoSemi | AssignStmtNoSemi | Expr
ForStep        := AssignStmtNoSemi | Expr
ForRangeStmt   := "for" "("? "val"? Type? IDENT ":" Expr ")"? Block
LabelStmt      := IDENT ":"
GotoStmt       := "goto" IDENT ";"
LetStmt        := LetStmtNoSemi ";"
LetStmtNoSemi  := "val" "(" IDENT ("," IDENT)+ ")" "=" Expr
                | "val" Type IDENT "=" Expr
                | "val" IDENT "=" Expr
                | Type IDENT "=" Expr
MultiAssignStmt:= IDENT ("," IDENT)+ "=" Expr ";"
AssignOp       := "=" | "+=" | "-=" | "*=" | "/=" | "%="
                | "&=" | "|=" | "^=" | "<<=" | ">>="
AssignStmtNoSemi := Expr AssignOp Expr
AssignStmt     := AssignStmtNoSemi ";"
DeleteStmt     := "delete" Expr ";"
AsmStmt        := "@" "asm" "(" AsmTarget ")" "{" AsmRawBody "}"
AsmTarget      := "\"x64\"" | "\"arm64\""
ExprStmt       := Expr ";"
                | IfExpr ";"?
                | MatchExpr ";"?
                | TryBlock ";"?
DeferStmt      := "defer" Expr ";"
ReturnStmt     := "return" Expr? ";"
```

说明：

- `Block` 末尾不带分号的 `Expr` 是块的值（表达式块）。没有尾表达式时块类型为 `void`。
- `@asm("x64" | "arm64" | "x86" | "arm") { ... }` 为 MSVC `__asm` 风格的无限制裸内联汇编块（不新增保留字，仍保持 43 个关键字）：必须声明 `"x64"`（Intel x86-64）、`"arm64"`（ARM A64）、`"x86"`（Intel i386，兼容 `linux-x86`/`windows-x86` PE32 ASLR）或 `"arm"`（`linux-arm` ARMv7-A A32 与 `windows-arm` ARMv7 Thumb-2 T32），严禁跨架构编译与静默跳过（`E0251`）；支持直接引用当前作用域局部变量/参数/全局变量/函数与块内局部标签跳转（`label:`）；不对 `@asm` 及所在函数做任何优化（直接绕过 `opt.zx` 与 ZIR，1:1 按书写顺序生成目标机器码）；仅由对应汇编检查器校验指令编码合法性（`E0411`）。
- `if` / `match` / `try { ... }` 是表达式；作为语句时尾部 `;` 可省略。`loop` / `while` / `for` 是语句，不需要 `;`。
- 普通表达式语句必须有 `;`。
- `break` / `continue` 只允许出现在循环（`loop` / `while` / `for`）体内（违反报 `E0214`）；在 `for` 中 `continue` 跳至步进子句或迭代计数器递增。
- `for` 的小括号可省略（与 `if`/`while` 一致）；无括号时头部禁止裸结构体字面量以避免与循环体 `{` 歧义。
- `goto label;` 支持函数内前向与后向跳转；未声明标签或跳入嵌套块/循环报 `E0214`，跨越 `defer` 注册点报 `E0218`；跳出含 `defer` 的块时按 LIFO 顺序执行退出块的 `defer`。
- `defer` 的表达式必须是函数调用或析构清理调用；作用域与退出规则见 §8。
- 变量声明的三种形式对应：`val int x = ...;`、`val x = ...;`、`int x = ...;`。显式类型声明必须有初始化器。
- `x = expr;` 在语法上是 `AssignStmt`；Sema 在当前作用域链查找 `x`：不存在则作为隐式局部变量声明，存在则赋值并做类型检查。
- 多返回值解构 `data, ok = f(src);` 只允许标识符列表（不支持 `_` 占位或嵌套模式）。
- 赋值不是表达式；不能写出 `a = b = c;`。

## 5. 表达式与优先级

### 5.1 完整运算符优先级表（从高到低）

| 优先级 | 类别 | 运算符 / 形式 | 结合性 |
| ---: | --- | --- | --- |
| 13 | 后缀 | `expr(...)` `expr[i]` `expr.field` `expr++` `expr--` `expr!!` `T::member` | 左结合 |
| 12 | 前缀 / 构造 / 错误传播 | `-x` `!x` `~x` `*x` `&x` `++x` `--x` `try expr` `sizeof(Type)` `new T(...)` | 右结合 |
| 11 | 类型转换 / 检查 | `expr as Type` `expr is Type` | 左结合 |
| 10 | 乘除取余 | `*` `/` `%` | 左结合 |
| 9 | 加减 | `+` `-` | 左结合 |
| 8 | 移位 | `<<` `>>` | 左结合 |
| 7 | 关系比较 | `<` `<=` `>` `>=` | 左结合 |
| 6 | 相等比较 | `==` `!=` | 左结合 |
| 5 | 按位与 | `&` | 左结合 |
| 4 | 按位异或 | `^` | 左结合 |
| 3 | 按位或 | `|` | 左结合 |
| 2 | 逻辑与 | `&&` | 左结合 |
| 1 | 逻辑或 | `\|\|` | 左结合 |

赋值（`=` `+=` `-=` `*=` `/=` `%=` `&=` `|=` `^=` `<<=` `>>=`）与 `delete expr;` 处于语句层（见 §4），不产生值。`-x as int` 解析为 `(-x) as int`（一元高于 `as`）；`delete obj.ptr;` 解析为 `delete (obj.ptr);`。

### 5.2 产生式文法（EBNF）

```ebnf
Expr        := OrExpr

OrExpr      := AndExpr ("||" AndExpr)*
AndExpr     := BitOrExpr ("&&" BitOrExpr)*
BitOrExpr   := BitXorExpr ("|" BitXorExpr)*
BitXorExpr  := BitAndExpr ("^" BitAndExpr)*
BitAndExpr  := EqExpr ("&" EqExpr)*
EqExpr      := RelExpr (("==" | "!=") RelExpr)*
RelExpr     := ShiftExpr (("<" | "<=" | ">" | ">=") ShiftExpr)*
ShiftExpr   := AddExpr (("<<" | ">>") AddExpr)*
AddExpr     := MulExpr (("+" | "-") MulExpr)*
MulExpr     := CastExpr (("*" | "/" | "%") CastExpr)*
CastExpr    := UnaryExpr (("as" | "is") Type)*
UnaryExpr   := ("!" | "~" | "-" | "*" | "&" | "++" | "--" | "try") UnaryExpr
             | "sizeof" "(" Type ")"
             | "new" IDENT ("<" TypeList ">")? "(" ArgList? ")"
             | PostfixExpr
PostfixExpr := PrimaryExpr (CallSuffix | IndexSuffix | FieldSuffix | "++" | "--" | "!" "!")*
CallSuffix  := ("<" TypeList ">")? "(" ArgList? ")"
IndexSuffix := "[" Expr "]"
FieldSuffix := "." IDENT
ArgList     := Arg ("," Arg)*
Arg         := (IDENT ":")? Expr

PrimaryExpr := Literal
             | IDENT
             | "this"
             | "super"
             | "(" Expr ")"
             | TupleExpr
             | StructLiteral
             | EnumConstructor
             | SliceLiteral
             | Lambda
             | Block
             | IfExpr
             | MatchExpr
             | TryBlock

TupleExpr      := "(" Expr "," Expr ("," Expr)* ","? ")"
StructLiteral  := IDENT ("<" TypeList ">")? "{" (FieldInit ("," FieldInit)* ","?)? "}"
FieldInit      := IDENT ":" Expr
EnumConstructor:= IDENT ("<" TypeList ">")? "::" IDENT ("(" ArgList? ")")?
SliceLiteral   := "[" (Expr ("," Expr)* ","?)? "]"
Lambda         := "(" LambdaParams? ")" ( "=>" Type LambdaBody | LambdaBody )
LambdaParams   := Param ("," Param)*
LambdaBody     := Block | "=>" Expr

IfExpr         := "if" Expr Block ("else" (IfExpr | Block))?
MatchExpr      := "match" Expr "{" MatchArm* "}"
MatchArm       := Pattern "=>" (Block | Expr) ","?
TryBlock       := "try" Block
```

### 5.3 表达式说明

- `if` / `match` / `try { ... }` / 块都是表达式；分支/块的最后表达式是值。没有 `else` 的 `if` 类型为 `void`，只能作语句。
- `try { ... }` 是纯语法糖的 `try` 块表达式：块内 `try` 失败时短路跳出该块（仅执行块内已注册的 `defer`/析构）并求值为对应 `Err`，正常到达块尾时求值为 `Ok(尾值)`（无尾表达式时为 `Ok(void)`）。当上下文期望类型为 `Result<T, E>` 时直接采用该类型；否则从块内 `try` 推断 `E`（缺省报 `E0203`），并构造 `Result<T, E>`。块内 `return` 仍返回外层函数。若需对普通块表达式执行一元 `try`，写作 `try ({ ... })`。
- `match` 的 arm 可以是块或表达式；逗号可省略。
- 结构体字面量：`Node { value: 1, next: null }`。字段必须使用 `:`；Sema 要求提供全部字段。
- 枚举构造：`Value::Int(42)`、`Value::Nil`。变体最多一个载荷值。
- 元组字面量：`(a, b)`，用于返回多值；`(a)` 仍是普通括号表达式。
- 切片字面量：`[]` 为空切片，`[1, 2, 3]` 为非空切片；空切片必须由显式类型上下文确定元素类型。
- Lambda：支持无捕获裸函数指针 `fn(...) => R` 与捕获闭包 `Fn(...) => R`；函数体可以是块或 `=> Expr`。
- `sizeof` 只接受类型，不接受表达式：`sizeof(Node)`、`sizeof(*u8)`。
- 索引：`slice[i]`、`str[i]`（返回 `u8`）、`*T` 指针下标。
- 字段：`vm.ip` 对 `VM`、`*VM` 及 `class` 实例都合法；自动解引用只做一层。
- 函数值：裸函数名可作函数指针使用；类型为对应的 `fn(T1, T2) => R`。
- 比较：数值/布尔/指针直接比较；`str` 与切片的 `==` / `!=` 由运行时/原生后端比较。
- `null` 只能与指针/切片类型兼容，不能参与算术。

## 6. 模式

```ebnf
Pattern := "_"
         | Type IDENT
         | IDENT ("(" IDENT ")")?
         | Literal

Literal := INT | FLOAT | STRING | "true" | "false" | "null"
```

- `_` 是通配符。
- `Type IDENT` 用于对 `any` 类型 scrutinee 进行运行时类型匹配与解包（例如 `int n => ...`、`str s => ...`）。
- `IDENT` 单独出现时：若 scrutinee 是枚举且 `IDENT` 是某个变体名，则匹配该变体；否则绑定整个值。
- `IDENT(binding)` 匹配带载荷的变体，并把载荷绑定到 `binding`。
- 字面量模式匹配整数、浮点、布尔、字符串、null。
- 变体模式不写枚举名；由 scrutinee 类型解析。构造时必须写 `Enum::Variant`。
- 当前版本不支持嵌套模式、范围模式和 `|` 或模式。

## 7. 歧义消解

1. **Lambda vs 括号表达式**：在表达式位置遇到 `(` 时，先尝试解析 `Type IDENT` 参数列表；若随后是 `=>`，则为 Lambda。失败则回退为普通括号/元组表达式。
2. **函数类型 vs Lambda**：类型位置 `(T1, T2) => R` 是函数类型；表达式位置 `(T a, T b) => R ...` 是 Lambda。类型位置不接受参数名。
3. **括号 vs 元组**：`(Expr)` 是括号表达式；`(Expr, Expr, ...)` 是元组字面量。空括号 `()` 不是表达式，只出现在 Lambda 参数列表或 `void` 函数类型中。
4. **结构体字面量 vs `if`/`while`/`match` 的块**：在 `if`、`while`、`match` 的 scrutinee 位置，裸 `IDENT {` 优先解释为随后块的开始；若要在该位置构造结构体，必须加括号：`if (Node { ... } != null) { ... }`。
5. **块表达式**：`{ ... }` 作为 PrimaryExpr 时是表达式块；作为 Stmt 时其值被丢弃。
6. **函数体简写**：`fn f() => T => Expr;` 中第一个 `=>` 后是返回类型，第二个 `=>` 后是表达式体。
7. **`else if`**：`else` 后既可以是 `if` 表达式，也可以是块。
8. **返回类型 vs 体箭头**：函数/Lambda 的返回类型本身可能是函数类型，导致 `=>` 同时可能是“函数类型箭头”或“函数体箭头”。解析器先按完整 `Type` 贪婪解析；若后面紧跟 `{` 或 `=>` 体标记，则采用该类型。若没有体标记，则回溯：顶层 `(T1, T2)`（包括 `*`/`[]` 包裹）按元组返回类型解析，随后 `=>` 作为表达式体。
   - `fn pair() => (int, bool) => (1, true);` 返回元组。
   - `fn identity() => (int) => int { return (int x) => int => x; }` 返回函数类型。
   - 复杂场景建议使用块体或括号明确意图。

## 8. 语义前置约定

以下是语法允许、但语义阶段必须执行的规则：

- **入口点**：可执行程序必须存在唯一 `fn main() => int`、`fn main() => void` 或 `fn main() => Result<int, E>`（编译库 `--lib=*` 或 `--emit=obj` 时可选；`Result` 返回 `Ok(code)` 时以 `code` 退出，返回 `Err(_)` 时向 stderr 打印错误信息并以退出码 `1` 退出）。
- **空值铁律**：右侧为 `null` 或 `[]` 的隐式声明必须写显式类型，例如 `*Node p = null;`、`[]u8 buf = [];`。
- **`val` 不可变**：`val` 声明的变量禁止重新赋值。
- **隐式声明**：`x = expr;` 在当前作用域链找不到 `x` 时声明新局部变量，类型取右侧；找到时赋值并校验类型。
- **多返回值**：`a, b = f(x);` 要求 `f` 返回二元组；名字可同时触发隐式声明或赋值。
- **`defer`**：采用词法作用域、编译期展开（与类对象 RAII 析构按 LIFO 顺序交织）。禁止在 `if`/`while`/`match` 条件体内注册；块退出与 `return` 前按内层到外层逆序执行，参数在 `defer` 语句处求值并保存。
- **Lambda 与闭包**：无捕获 Lambda 可直接作为裸函数指针 `fn(...) => R`；捕获外层局部变量的闭包类型为胖指针 `Fn(...) => R`（`{ fn_ptr, env_ptr }`）。
- **结构体/枚举**：按值布局；禁止直接或间接的无限大小递归（指针/切片可以打破递归）。
- **`match` 穷尽性**：枚举 scrutinee 必须覆盖所有变体或包含 `_`；`any` 必须覆盖 `{int, u8, float, bool, str}` 全部 5 种类型或包含 `_`；整数/字符串等必须包含 `_`。
- **`printf` 与格式化**：`std/io/console` 提供 `printf(any v)`（单参打印动态值或字面量输出普通运行时 `str`）与 `printf(str fmt, ...any args)`。当格式串用于多参 `printf` 或单参格式串为编译期常量（字符串字面量或 `val str` 常量）且含 `{`/`}`/`%` 时，语义阶段统一解析并严格校验：
  - 支持 `{{`/`}}` 转义花括号、`%%` 转义百分号；
  - 支持 `{name}` 具名变量插值、`{}` 位置占位符、`{%spec}` / `{name%spec}` 与裸 C `%[flags][width][.precision][length]conv` 说明符（`d`/`i`/`u`/`x`/`X`/`o`/`f`/`F`/`g`/`G`/`s`/`c`/`p`/`b`，花括号内省略转换符的 `{%.2}` / `{score%.2}` 等价于 `.2f`）；
  - 允许在同一格式串内混用 `{name}`、`{{}}`、`{}` 与 `%spec`，但要求显式实参个数严格等于位置占位符总数（不足或多余均报 `E0206`）；在**未使用 `%`** 的前提下混用 `{name}` 与 `{}` 会发出警告 `W0201`（推荐统一使用 `{name}`）；
  - 多参 `printf(fmt, ...)` 的 `fmt` 必须是编译期常量字符串（字面量或常量 `val str`），否则报 `E0202`；非法格式说明符或未闭合 `{`/未匹配 `}` 报 `E0202`。
- **`@extern` 与 `@export`**：`@extern("native")` 绑定内置原生原语；`@extern("c")` 绑定外部 C ABI 库符号（可配合 `link "lib";`）；`@export("c") pub` 导出 FFI-safe 函数符号。
- **全局变量**：初始化器为常量表达式；按源码顺序生成，保持确定性。

## 9. 示例

```zynx
import "std/io/console";

struct Node {
    int value;
    *Node next;
}

enum Value {
    Nil,
    Int(int),
    Str(str),
}

fn is_truthy(Value v) => bool {
    return match v {
        Nil => false,
        Int(n) => n != 0,
        Str(s) => s.len > 0,
    };
}

fn main() => int {
    Node node = Node { value: 7, next: null };
    printf("truthy = {}\n", is_truthy(Value::Int(node.value)));
    println("ok");
    return node.value;
}
```

该示例覆盖导入、结构体、指针、枚举、载荷模式、结构体字面量、字段访问、`match`、`printf` 与显式返回值；用当前 `zynxc` 编译后可输出 `truthy = true` 与 `ok`，并以 `7` 退出。

## 10. `try`、`=>` 符号总览与 `--strict` 模式（已实现）

### 10.1 `class`、`interface`、泛型类型与 ABI 约定

- `class` / `interface`、`Fn` 闭包与 C ABI 布局细节详见 [adr-abi-v2.md](./adr-abi-v2.md)（当前生效）、[adr-abi-v1.md](./adr-abi-v1.md)、[adr-object-model.md](./adr-object-model.md) 与 [adr-generic-types.md](./adr-generic-types.md)。
- 泛型 `struct<T>` / `enum<T>` / `class<T>` 采用编译期单态化，嵌套泛型 `>>` 自动拆分。
- `~ClassName()` 作为析构函数声明（由 `~` + 类名组成）；`link "lib";` 声明外部库依赖，与 CLI `-l` 协同。

### 10.2 `try` 错误传播与 `try` 块语义

- 操作数必须为 `Result<T, E>`（2 变体 `Ok(T)` / `Err(E)`），否则报 `E0241`；
- 在 `try { ... }` 块外，外层函数返回类型必须为 `Result<_, E>`，否则报 `E0240`；
- 在 `try { ... }` 块内，`try` 的目标收拢为最内层 `try` 块：
  - 若上下文期望类型为 `Result<T, E>`，则块内 `try` 的错误类型必须与 `E` 一致（否则报 `E0242`），块尾值必须兼容 `T`（否则报 `E0202`）；
  - 否则由块内首个 `try` 推断 `E`（块内无 `try` 且无期望 `Result` 类型时报 `E0203`），后续 `try` 的错误类型必须与该 `E` 一致（否则报 `E0242`），块类型为 `Result<T, E>`（要求已导入 `std/core/result` 中的 `Result<T, E>`）；
  - 遇到 `Err(e)` 时，按 LIFO 顺序仅执行该 `try` 块内已注册的 `defer` 与 RAII 析构函数后短路跳出该块并求值为 `Err(e)`；正常到达块尾时求值为 `Ok(尾值)`（无尾表达式时为 `Ok(void)`），并执行该块自身的 `defer`/析构；
  - 嵌套 `try` 块各自独立，块内 `return` 仍返回外层函数。
- 操作数与外层函数或 `try` 块的错误类型 `E` 必须一致，否则报 `E0242`；
- 在函数级 `try` 传播中，遇到 `Err(e)` 时，按 LIFO 顺序执行当前函数所有已注册的 `defer` 与 RAII 析构函数后提前返回 `Result::Err(e)`（运行期语义详见 [runtime-semantics.md](./runtime-semantics.md)）。

### 10.3 `=>` 符号用法总览表

| 场景 | 写法示例 | 含义 |
| --- | --- | --- |
| 函数返回类型 | `fn add(int a, int b) => int { ... }` | 分隔形参列表与返回类型 |
| 单表达式函数体 | `fn double(int x) => int => x * 2;` | 隐式返回右侧表达式（可省略返回类型写成 `fn double(int x) => x * 2;`） |
| 函数 / 闭包类型 | `fn(int) => int` / `Fn(int) => int` | 分隔函数类型参数列表与返回类型 |
| Lambda 表达式 | `(int x) => int => x * factor` | 分隔 Lambda 签名与表达式体 |
| `match` 分支 | `Some(v) => v,` | 分隔匹配模式与分支结果表达式 |

> 推荐风格：具名函数与 Lambda 当返回类型复杂时优先使用块体 `{ return ...; }`，避免连续双箭头嵌套降低可读性。

### 10.4 `--strict` 严格模式

- 启用 `zynxc build --strict ...` 时，禁止裸赋值形式的隐式变量声明（如 `conut = 2;`），报诊断码 `E0243`；若当前作用域内存在编辑距离 ≤ 2 的相近标识符，自动附带 `did you mean '...'?` 拼写提示。

### 10.5 Phase B/C 新增语法与属性

- **定宽数值类型与 `@repr(C)`**：支持 `i8`/`i16`/`i32`/`u16`/`u32`/`u64`/`f32`（及 `i64`/`f64` 别名），`@repr(C) struct S { ... }` 按 C 自然对齐锁定字段布局（`sizeof` 返回精确字节数）。
- **`@error("EUXXX", "message");`**：顶层编译期用户诊断属性，错误码必须匹配 `EU` + 3 位大写十六进制（如 `"EU0A3"`）；解析阶段生成 `IT_ERROR` 项，语义阶段输出 `error[EU0A3]: message` 并以退出码 `1` 终止。
- **默认参数与命名参数**：函数形参尾部可声明默认值 `= Expr`；调用点支持位置参数后接命名参数 `IDENT: Expr`（按形参名重排并自动补齐默认值，降级为普通定长调用）。
- **扩展函数（`this` 接收者）**：顶层函数首个形参可加 `this`（如 `fn normSq(this Vec2 v) => float => ...;`），通过 `v.normSq()` 做静态解析重写，零运行时虚表开销。
- **元组解构声明**：`val (a, b) = pairVals();` 从元组返回值一次绑定多个不可变局部变量（`a, b = ...;` 多重赋值/隐式声明语法继续保留）。
- **非空/解包后缀 `!!`**：对 `Option<T>`、`*T` 或 `[]T` 执行解包断言；`None` 或 `null` 时触发运行时安全陷阱（退出码 `101`）。

### 10.6 调用决议规则（重载 × 泛型 × 变参 × 默认/命名参数）

以下规则精确描述 `compiler_zx/sema.zx` 的当前调用解析顺序：

1. **命名参数与默认参数重排**：若调用点含命名参数（`name: value`），或唯一候选为非变参函数且实参数少于形参数，则按**注册顺序**扫描非变参且非泛型（`has_variadic == 0 && tp_len == 0`）候选，验证位置参数不得出现在命名参数之后、每个形参最多绑定一次、缺省槽位均有默认值，并采用**首个匹配候选**重写实参列表。当前泛型函数与变参函数不参与默认/命名参数重排。
2. **显式类型实参与实参数量过滤**：若调用点给出 `<T...>`，则仅保留 `tp_len` 相等的候选；变参候选要求实参数 `>= params_len - 1`，普通候选要求相等。
3. **候选打分与二义性**：对每个候选执行参数类型统一与推断（`unify_pattern_ty`），按固定公式评分（越低越优）：
   `score = (has_variadic * 2 + any_box) * 10 + (if tp_len > 0 { 1 } else { 0 })`
   - 精确非变参非泛型匹配（`0`）优于泛型精确匹配（`1`），两者均优于 `any` 装箱（`10`/`11`）及变参匹配（`20`/`21`/`30`/`31`）。
   - 无可行候选报 `E0206`（`no matching overload`）；最低分并列候选数 `> 1` 报 `E0206`（`ambiguous overloaded call`）。
4. **已知边界**：`any` 装箱与否作为统一布尔标志（`any_box ∈ {0, 1}`）计分，不区分发生装箱的参数个数；泛型模板在选中后再按推断实参单态化并逐参复核 `Fn` → 裸 `fn` 转换（违规报 `E0217`）。


