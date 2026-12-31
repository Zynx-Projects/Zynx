# 架构决策记录 002：Zynx 内部 ABI v2（寄存器调用约定）

- **状态**：已接受——已在 `macos-arm64`、`linux-arm64`、`linux-x64` 与 `windows-x64` 全部四个原生目标实现
- **日期**：2026-12-29
- **取代范围**：取代 [adr-abi-v1.md](./adr-abi-v1.md) 第 3.1 节在全部四个原生目标上的参数与返回值传递规则
- **适用范围**：全部四个 64 位原生目标（`g_ptr_size = 8`）：`compiler_zx/native/codegen_arm64.zx`、`runtime_arm64.zx`、`runtime_macos_arm64.zx`、`runtime_linux_arm64.zx`、`codegen_x64.zx`、`runtime_x64.zx`、`runtime_linux_x64.zx`、`runtime_windows_x64.zx` 以及 ZIR 原生代码生成器（`zir_try_emit_arm64`、`zir_try_emit_x64`）。WASM 与 32 位原生目标分别见 [adr-wasm.md](./adr-wasm.md) 与 [adr-32bit.md](./adr-32bit.md)。

## 1. 背景与问题

在内部 ABI v1（见 [adr-abi-v1.md](./adr-abi-v1.md)）下，ARM64 上的每次 Zynx 内部调用都将全部参数写入栈槽（`[sp+0]`、`[sp+8]`……），再从 `[x29+16]` 起读取，`sret` 位于 `[sp+0]`，`float`/`f32` 返回值则以原始位模式放在 `x0` 中。这会在每次标量调用上产生不必要的存储到加载转发延迟以及通用/浮点寄存器间的 `fmov` 来回搬运。

## 2. 决策：基于寄存器的内部 ABI v2

### 2.1 ARM64 参数分类与分配

`macos-arm64` 与 `linux-arm64` 上的全部 Zynx 内部调用（包括 `@extern("native")` 运行时桩、裸 `fn` 指针、捕获闭包、构造/析构函数、清理胶水代码与 ZIR 代码生成函数）均遵循以下规则。参数严格按从左到右扫描，维护两个独立寄存器计数（`gp = 0`、`fp = 0`）和一个栈偏移游标（`stk = 0`）：

1. **隐藏 `sret` 指针**（返回类型为聚合体，即 `xl_is_aggregate(ret_ty)`、`size > 8` 字节时）：
   - 通过 **`X8`** 传递（与 DarwinPCS/AAPCS64 一致），**不**消耗 `X0..X7`。
   - 被调用方将返回值写入 `*X8`，同时在 `X0` 中返回 `sret`。
2. **捕获闭包 `env_ptr`**（用于 `cap_len > 0` 的 Lambda 或 `Fn(...)` 间接调用）：
   - 作为**末尾**通用寄存器参数传递（在全部用户参数之后）：若 `gp < 8` 则放入 `X0 + gp`，否则写入 `[sp + stk]`。
   - 将 `env_ptr` 放在末尾可保证裸 `fn` 指针与无捕获 Lambda（`cap_len == 0`）强转为 `TY_CLOSURE`（`{fn_ptr, null}`）时布局兼容：用户参数仍留在 `X0..X7` / `D0..D7` / `S0..S7`，多余的尾随 `env_ptr` 可安全忽略。
3. **标量通用/指针参数**（`int`、`bool`、`u8`、`i8`、`i16`、`i32`、`u16`、`u32`、`u64`、`char`、`*T`、裸 `fn`、以及 `<= 8` 字节的无载荷枚举）：
   - 若 `gp < 8`：通过 **`X0 + gp`** 传递（`gp += 1`）。窄有符号类型按值位宽做符号扩展或由调用方提升；窄无符号类型在 64 位寄存器中做零扩展。
   - 否则：放在栈上 `[sp + stk]`，`stk += 8`。
4. **标量浮点参数**（`TY_FLOAT` / `f64`、`TY_F32` / `f32`）：
   - 若 `fp < 8`：通过 **`D0 + fp`**（`TY_FLOAT`）或 **`S0 + fp`**（`TY_F32`）传递（`fp += 1`）。
   - 否则：放在栈上 `[sp + stk]`，`stk += 8`。
5. **聚合参数**（`str`、`[]T`、`struct`、元组、`any`、`class` 值、捕获 `Fn`、带载荷 `enum`——任何 `size > 8` 字节的类型）：
   - 在调用方传出栈区 `[sp + stk]` 处内联传递，`stk += align_up(size, 8)`。
   - 与 ABI v1 保持一致的大值布局，避免无谓跨寄存器拷贝多字结构体，并使栈/变参/闭包降级保持简单确定。

### 2.2 ARM64 返回值

- **聚合体（`xl_is_aggregate(ret_ty)`）**：写入 `*X8`，同时将 `X8` 返回到 `X0`。
- **标量通用/指针（`<= 8` 字节）**：通过 **`X0`** 返回。
- **`TY_FLOAT`（`f64`）**：通过 **`D0`** 返回。
- **`TY_F32`（`f32`）**：通过 **`S0`** 返回。
- **`void` / `never`**：未指定。

### 2.3 目标原生 x86-64 内部 ABI v2

x86-64 直接对齐各自操作系统的原生 C ABI，同时保持聚合参数（`> 8` 字节）内联走栈、闭包 `env_ptr` 尾随：

| 目标 | 通用参数寄存器 | 浮点参数寄存器 | 隐藏 `sret` | 影子空间 | 栈基址（调用方 / 被调用方） | 返回值 |
| --- | --- | --- | --- | --- | --- | --- |
| `linux-x64`（SysV AMD64） | `RDI, RSI, RDX, RCX, R8, R9`（6 个） | `XMM0..XMM7`（8 个） | `RDI`（占用第 0 个通用槽） | `0 B` | `[rsp+0]` / `[rbp+16]` | `RAX` / `XMM0`（`f64` `movsd`、`f32` `movss`） / `*RDI` + `RAX` |
| `windows-x64`（Win64） | 按位置 `RCX, RDX, R8, R9`（4 个） | 按位置 `XMM0..XMM3`（4 个） | `RCX`（占用第 0 个位置槽） | `32 B` | `[rsp+32]` / `[rbp+48]` | `RAX` / `XMM0`（`f64` `movsd`、`f32` `movss`） / `*RCX` + `RAX` |

两个 x86-64 目标上的聚合参数（`> 8` 字节）均从目标栈基址起内联放在栈上，不消耗寄存器槽位；`env_ptr` 同样位于末尾以保持与 ARM64 一致的 `TY_CLOSURE` 转换兼容性。

### 2.4 栈帧、栈展开与寄存器保存

- 标准帧指针链（`stp x29, x30, [sp, #-16]!; mov x29, sp`）与每个 `bl`/`blr` 调用点 16 字节 `sp` 对齐仍为强制约束，确保崩溃回溯与 `zxdb` 栈展开行为一致。
- 被调用方保存寄存器仍为 `X19..X28` 与 `D8..D15`（以成对 `STP`/`LDP` 保存与恢复）。
- 暂存寄存器：`X9..X15`、`X16/X17`（跳板/偏移合成）、`D0..D7`、`V16..V31`。
- DWARF v4 继续相对于 `X29` 描述每个溢出或落槽的局部变量（`ag_sym_slot`）。

### 2.5 C ABI 边界

`@extern("c")` 与 `@export("c") pub` 边界仍严格遵循平台 C ABI（`macos-arm64` 为 DarwinPCS，`linux-arm64` 为 AAPCS64）。由于内部 ABI v2 在 `X0..X7`、`D0..D7`/`S0..S7`、`X8` `sret` 与 `D0`/`S0`/`X0` 返回上均与 AAPCS64/DarwinPCS 对齐，C ABI 跳板变得更薄，消除了 `fmov` 返回搬运。

### 2.6 自举与回滚说明

- `bootstrap/stage0/zynxc-macos-arm64`（`v0.2.2`）在 ABI v1 下从源码编译 `compiler_zx/` 产出 `zynxc_1`；`zynxc_1` 在 ABI v2 下生成 `zynxc_2`，`zynxc_2` 再在 ABI v2 下生成 `zynxc_3`（验证 `sha256(zynxc_2) == sha256(zynxc_3)`）。
- 8 段式 `ZPX1` `.zp` 包默认保存预编译优化的 `ZXB1` 二进制 AST（仅 `--with-source` 附带 `ZXA1` 源码归档），消费端在当前编译器 ABI 下重新生成机器码，不嵌入已编译目标代码，因此不会破坏 `.zp` 运行时二进制兼容性（见 [adr-abi-v1.md](./adr-abi-v1.md) 第 5 节）。

## 3. 验证要求

1. 固定点确定性：`macos-arm64` 与 `linux-arm64` 上均满足 `sha256(zynxc_2) == sha256(zynxc_3)`。
2. 跨操作系统确定性：`macOS -> linux-arm64 == Linux 原生`、`Linux -> macos-arm64 == macOS 原生`。
3. 完整 `zxtest --opt --binfmt-verify` 通过，以及 `--zir -O2` 差分一致。
4. 混合寄存器压力测试（`>8` 个通用参数 + `>8` 个浮点参数 + `str` + `sret` + 捕获闭包 + `f32`/`f64` 返回 + 递归调用）。
