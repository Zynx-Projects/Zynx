# 架构决策记录 003：WebAssembly 后端（`wasm32-browser` 与 `wasm32-wasi`）

- **状态**：已接受（已实现并验证，`zynxc.wasm` 达成 `gen2 == gen3` 不动点）
- **日期**：2026-12-30
- **适用范围**：`compiler_zx/native/wasm_enc.zx`、`runtime_wasm.zx`、`codegen_wasm.zx`、`std/sys/wasm_rt.zx`、`web/`、`lib/zynx_binfmt/verify.zx`

## 1. 背景与目标

Zynx 需要同时具备两项能力：

1. 将用户 `.zx`/`.zm` 程序直接编译为确定性 `.wasm` 二进制模块（不依赖外部工具链），在浏览器与 WASI 宿主中运行；
2. 将纯 Zynx 自托管编译器 `compiler_zx/` 自身编译为 `zynxc.wasm`，配合 `web/` 宿主运行时与内存虚拟文件系统，实现浏览器内“编译 → 实例化 → 运行”。

## 2. 目标标识

| 目标名 | 别名 | 常量 | `os_id()` | `arch_id()` | 指针字节 | 宿主导入模块 |
| --- | --- | --- | --- | --- | --- | --- |
| `wasm32-browser` | `wasm32`、`wasm` | `XTARGET_WASM32 = 5` | `OS_WASM = 4` | `ARCH_WASM32 = 5` | `4` | `zynx_env_v1` |
| `wasm32-wasi` | `wasi` | `XTARGET_WASI = 6` | `OS_WASI = 5` | `ARCH_WASM32 = 5` | `4` | `wasi_snapshot_preview1` |

## 3. 类型映射与内存布局

采用 32 位线性内存并保持 Zynx `int` 为 64 位（参见 [adr-32bit.md](./adr-32bit.md)）：

| Zynx 类型 | WASM 值类型 | 内存大小 / 对齐 | 说明 |
| --- | --- | --- | --- |
| `int`、`i64`、`u64` | `i64` | 8 / 8 | 二进制补码 64 位 |
| `i8`、`u8`、`bool` | `i32` | 1 / 1 | 窄类型按位宽符号扩展或零扩展 |
| `i16`、`u16` | `i32` | 2 / 2 | 同上 |
| `i32`、`u32`、无载荷小枚举 | `i32` | 4 / 4 | 同上 |
| `float`（`f64`） | `f64` | 8 / 8 | IEEE-754 双精度 |
| `f32` | `f32` | 4 / 4 | IEEE-754 单精度 |
| `*T`、裸 `fn` | `i32` | 4 / 4 | 线性内存偏移 / 函数表下标 |
| `str` | 聚合体（`i32` 指针） | 16 / 8 | `{ ptr@0 (4B), pad@4 (4B), len@8 (8B) }` |
| `[]T` | 聚合体（`i32` 指针） | 24 / 8 | `{ ptr@0 (4B), pad@4 (4B), len@8 (8B), cap@16 (8B) }` |
| `any` | 聚合体（`i32` 指针） | 24 / 8 | 与 64 位布局一致 |
| `Fn`、`interface` | 聚合体（`i32` 指针） | 8 / 4 | `{ fn_idx@0 (4B), env_ptr@4 (4B) }` |
| `class`（多态） | 聚合体（`i32` 指针） | 指针槽 4B | `__vptr@0 (4B)`，字段按自然对齐 |

转换规则：`ptr as int` 按无符号扩展（`i64.extend_i32_u`）；`int as *T` 截断低 32 位（`i32.wrap_i64`）。

## 4. 调用约定与影子栈 ABI

1. **标量参数**：直接映射为 WASM 函数参数。
2. **聚合参数**（`xl_is_aggregate(ty)`）：调用方在影子栈上复制副本，并传入 `i32` 指针。
3. **聚合返回值（`sret`）**：隐式 `i32` 指针作为第 0 个参数传入，WASM 函数无返回值。
4. **影子栈**：由可变全局 `$sp`（`i32`）管理，向下增长；默认 1 MiB（可通过 `--wasm-stack-size` 调整）。聚合局部变量、被 `&` 取地址的局部变量以及 `is_boxed` 捕获变量位于影子栈帧中；其余标量位于 WASM 局部槽。
5. **闭包与 `call_indirect`**：由于 WebAssembly 的 `call_indirect` 严格检查签名一致性，不支持原生后端的“末尾多余 `env_ptr` 参数忽略”技巧。裸 `fn` 与无捕获 Lambda 转换为 `Fn(...)` 时，编译器生成丢弃 `env` 的适配 thunk 函数，统一以 `(..., env: i32)` 签名调用。
6. **虚表与接口表**：存入线性内存数据段，条目为 4 字节函数表下标。

## 5. 线性内存布局

```text
[0, 1024)             空指针保护区（null == 0）
[1024, data_end)      静态只读与可写数据段（active segment；全零尾部不写出）
[data_end, stack_top) 影子栈（向下增长，16 字节对齐，默认 1 MiB）
[stack_top, ∞)        堆区（由 std/sys/wasm_rt.zx 分配器经 memory.grow 扩展）
```

默认导出符号：`memory`、`_start`、`__zynx_alloc`、`__zynx_free`，以及全部 `@export("wasm") pub fn`。`--wasm-reactor` 模式保留导出接口而不执行进程退出语义。

## 6. 外部 ABI 与内建指令

在保留 `@extern("c")`、`@extern("native")`、`@export("c")` 的基础上新增：

- `@extern("wasm") link "<module>" fn ...;`：从宿主指定模块导入函数（省略 `link` 时默认 `"env"`）。
- `@extern("wasm-intrinsic") fn ...;`：编译期直接展开为 WASM 内建指令（如 `memory.size`、`memory.grow`、`memory.copy`、`memory.fill`、`unreachable`）。
- `@export("wasm") pub fn ...;`：导出为 WASM 模块导出函数。

边界签名仅允许可直接映射为 WASM 值类型（`i32`/`i64`/`f32`/`f64`/`void` 或指针/裸标量）的参数与返回值，否则报 `E0413`。

## 7. 原语映射与可达性 `E0401` 规则

| 原语类别 | `wasm32-browser`（`zynx_env_v1`） | `wasm32-wasi`（`wasi_snapshot_preview1`） |
| --- | --- | --- |
| 控制台（`print`、`eprint`、`read_byte`） | `write`、`read` | `fd_write`、`fd_read` |
| 退出（`exit_proc`） | `exit`（宿主抛出 `ZynxExit` 展开） | `proc_exit` |
| 参数与环境（`arg_*`、`env_get`） | `args_*`、`env_*` | `args_sizes_get`/`args_get`、`environ_sizes_get`/`environ_get` |
| 时间（`clock_monotonic_ns`、`sleep_ms`） | `clock_ns`、`sleep_ms` | `clock_time_get`、`poll_oneoff` |
| 文件与目录（`read_file`、`write_file`、`dir_*` 等） | 宿主内存虚拟文件系统 | `path_open`、`fd_*`、`path_*`、`fd_readdir` |
| 堆内存（`alloc`、`realloc_bytes`、`free`、`str_free`） | `std/sys/wasm_rt.zx` 纯 Zynx 分配器 | 同左 |
| 内联原语（`copy_bytes`、`str_from_parts`、`atomic_*`、`os_id`、`arch_id`） | 直接生成指令或常量 | 同左 |
| 不可移植原语（`run_cmd`、`run_cmd_capture_raw`、`thread_*`、`dl_*`、`ffi_call*`、`linux_syscall6`） | **可达时**报 `E0401` | **可达时**报 `E0401` |

**可达性规则**：WASM 目标始终先执行 `os_id()` / `arch_id()` 目标常量折叠与死分支裁剪，再从入口函数与全部 `@export("wasm")` 导出函数出发计算可达函数集。仅当不可移植原语处于可达调用路径上时才报 `E0401`，避免因导入 `std/sys/os`（其中声明了 `run_cmd`、`linux_syscall6`）导致无关程序无法编译。

## 8. 控制流、陷阱与错误码

- 结构化控制流（`if`、`while`、`loop`、`for`、`match`、`break`、`continue`、`return`）直接映射为 `block`/`loop`/`if`/`br`/`br_if`。
- `goto` / 标签、`--zir`、`-g`、`--emit=obj`、`--lib=static|dynamic` 首版报 `E0412`。
- 运行时安全检查（越界、除零、`INT_MIN / -1`、`!!`）调用 `__zx_panic_loc`，向 stderr 写出 `panic: <reason> at <rel>:<line>\n` 并以退出码 `101` 结束。`--unchecked` 关闭检查。
- 错误码新增 `E0412`–`E0416`（见 [design.md](./design.md)）。

## 9. 确定性

WASM 二进制输出不包含时间戳、随机数、进程标识或绝对路径。所有类型、函数、全局、导出与数据段按源码注册顺序生成，相同输入两次构建保证逐字节一致。

## 10. 宿主目录与 JS 约定

浏览器与 Node 宿主胶水位于仓库根目录 `web/`：

- `web/zynx-host.mjs`：无依赖 ES 模块，实现 `zynx_env_v1`、浏览器 WASI 垫片、内存虚拟文件系统、UTF-8 编解码与 `ZynxExit` 处理。
- `web/zynx-run.mjs`：Node 命令行运行器，供 `zxtest --target wasm32-*` 与 `zynxc run --target wasm32-*` 调用。
- `web/playground/`：浏览器内加载 `zynxc.wasm` 与标准库虚拟归档，完成编译、实例化与运行。

Node 仅作为可选测试与 `run` 宿主运行器，不进入编译、自举或离线打包链。
