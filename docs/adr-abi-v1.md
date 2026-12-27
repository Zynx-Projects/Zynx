# ADR-001: Zynx Native ABI v1 Specification

- **Status**: Accepted design record — implemented subset in Zynx v0.1.0
- **Date**: 2026-12-13
- **Scope**: `zynxc` (`windows-x64`, `linux-x64`, `macos-arm64`), `.zp` packages, DWARF debug info, `zxdb`

> **阅读提示**：本 ADR 记录 Native ABI v1 的设计目标。v0.1.0 实现与本文存在差异时，以 [grammar.md](./grammar.md)、[design.md](./design.md)、[stdlib.md](./stdlib.md) 与测试为准。§4 的完整 C ABI FFI 与 §5 的旧 `.zp` 描述在实现中并不完整：当前编译器只校验 `@export("c")` 的 FFI-safe 签名，直接 `@extern("c")` 仍受已实现库/符号限制；`.zp` 实际为 `ZPX1` 源码+对象载荷（见 §5）。

## 1. Purpose

Before introducing capturing closures, `class` vtables, DWARF debugging symbols, static/dynamic library linking, or the ZIR/LSRA optimizer, Zynx freezes **Native ABI v1** so that:

1. `zynxc` (compiler), `zxdb` (debugger), and `.zp` (precompiled libraries) share one canonical binary contract.
2. ZIR/LSRA register allocation and DWARF location descriptions do not break calling conventions or stack unwinding.
3. C FFI boundaries are strictly separated from Zynx-internal representations.

## 2. Primitive & Composite Layout

All supported v1 targets (`windows-x64`, `linux-x64`, `macos-arm64`) are little-endian 64-bit LP64/LLP64 platforms where Zynx scalar widths are target-independent:

| Type | Size (bytes) | Alignment (bytes) | Representation |
| --- | ---: | ---: | --- |
| `void` | 0 | 1 | No storage |
| `bool` | 1 | 1 | `0` = `false`, `1` = `true` |
| `u8` | 1 | 1 | Unsigned 8-bit integer |
| `int` | 8 | 8 | Signed 64-bit two's-complement (`i64`) |
| `float` | 8 | 8 | IEEE 754 `f64` |
| `*T` | 8 | 8 | Raw 64-bit address (`0` = `null`) |
| `str` | 16 | 8 | `{ *u8 ptr @ 0, int len @ 8 }` (UTF-8 byte slice) |
| `[]T` | 24 | 8 | `{ *T ptr @ 0, int len @ 8, int cap @ 16 }` |
| `any` | 24 | 8 | `{ int tag @ 0, payload @ 8..24 }`（tag：`0=int, 1=u8, 2=float, 3=bool, 4=str`；`str` 载荷占用 offset 8 起的 16 字节） |
| Bare `fn(...) => R` | 8 | 8 | Direct code pointer (no capture environment) |
| Capturing `Fn(...) => R` | 16 | 8 | Fat pointer `{ *void fn_ptr @ 0, *void env_ptr @ 8 }` |
| `interface I` | 16 | 8 | Fat pointer `{ *void data_ptr @ 0, *void itable_ptr @ 8 }` |
| `struct` | C-aligned sum | max(field align) | Fields laid out in declaration order, padded to struct align |
| `enum` | 有载荷时 `align_up(payload_off + max_payload, align)`；无载荷时 4 | `max(4, payload_align)` | 32 位 `tag` @ 0；载荷 @ `align_up(4, payload_align)`；无载荷时 size = 4 |
| Tuple `(T0, T1, ...)` | C-aligned sum | max(elem align) | Same layout rule as anonymous `struct` |

## 3. Zynx Internal Calling Convention (ABI v1)

### 3.1 Frame & Stack Discipline

- **Frame pointer preserved**: Every Zynx function establishes a standard frame (`push rbp; mov rbp, rsp` on x86-64; `stp x29, x30, [sp, #-16]!; mov x29, sp` on ARM64) so frame-pointer unwinding works even before full `.eh_frame`/`.pdata` CFI decoding.
- **Stack alignment**: `rsp` / `sp` is 16-byte aligned at every `call` / `bl` site.
- **Parameter passing**:
  - Each parameter occupies an 8-byte-aligned slot on the caller's outgoing argument area (`[rbp + 16]` / `[x29 + 16]` upward).
  - Composites (`str`, `[]T`, `struct`, `enum`, `tuple`, `any`, `class` value, capturing `Fn`) occupy `align_up(size, 8)` bytes inline in caller stack order.
  - **Sret (hidden return pointer)**: If return type size `> 8` bytes (i.e. non-scalar), the caller allocates a return slot and passes its address as the **first** hidden stack argument at `[rbp + 16]` / `[x29 + 16]`; user arguments begin at `+24`. Callee writes the return value into `*sret` and returns `sret` in `rax` / `x0`.
  - **Scalar return (`<= 8` bytes)**: Returned in `rax` (x86-64) or `x0` (ARM64). (`float` is returned as raw IEEE-754 bits in `rax`/`x0` in ABI v1.)
- **ZIR/LSRA Compatibility**: Callee-saved register preservation (`rbx, r12..r15` on Linux/Win64 + `rsi, rdi` on Win64; `x19..x28` on ARM64) is mandatory once LSRA allocates non-volatile registers.

### 3.2 Bare `fn` vs Capturing Closure ABI

Zynx **explicitly distinguishes** non-capturing function pointers from capturing closures:

1. **Bare function pointer** (`fn(A) => B`, 8 bytes):
   - Holds a direct instruction address.
   - Zero heap allocation; directly comparable (`f == g`); directly passable to `@extern("c")` callbacks (via C-ABI thunk when signature is FFI-safe). Taking a bare `fn` pointer to an `@export("c") pub` function resolves to the generated C-ABI wrapper entry (`xg_export_c_label` / `ag_export_c_label`), which preserves callee-saved GPRs (and `XMM6..XMM15` on Win64 / `D8..D15` on AAPCS64) and forwards register + stack arguments.
   - Non-capturing lambdas coerce implicitly to bare `fn` AND to capturing `Fn` (with `env_ptr = null`).
2. **Capturing closure** (`Fn(A) => B`, 16 bytes):
   - Layout: `{ *void fn_ptr @ 0, *void env_ptr @ 8 }`.
   - Trampoline calling convention: `env_ptr` is passed as an implicit first argument (immediately after `sret` if any, before user arguments).
   - **Environment ownership**: Reference-counted heap header `{ int rc @ 0, *void drop_fn @ 8, <captured fields @ 16..> }`:
     - Non-escaping closures passed directly to synchronous callees may be stack-allocated (`rc = 0` sentinel, no heap free).
     - Escaping closures allocate a heap env (`rc = 1`); copying increments `rc`, scope exit decrements `rc` and invokes `drop_fn(env_ptr)` when `rc == 0`.
     - Mutable captures (`var`) that escape are boxed into a shared heap cell `{ int rc @ 0, T value @ 8 }` (upgraded to atomic `rc` / explicit synchronization before multithreading in Phase 6).
   - Capturing `Fn` is **forbidden** across `@extern("c")` / `@export("c")` boundaries (`E0225`).

## 4. C ABI Interop (`@extern("c")` / `@export("c") pub`)

### 4.1 FFI-Safe Type Subset

Only the following types may cross `@extern("c")` or `@export("c") pub` boundaries:

- `void`, `bool`, `u8`, `int` (C `int64_t`), `float` (C `double`)
- Raw pointers `*T` (where `T` is FFI-safe or opaque)
- `@repr(C) struct` whose fields are all FFI-safe
- Bare `fn(...) => R` whose parameter/return types are all FFI-safe

The following types are **rejected at compile time** (`E0225`) on C ABI declarations:
- `str`, `[]T`, `any`, `enum` (with payload), `tuple`, `class`, `interface`, capturing `Fn`.
- Users pass C buffers via `(*u8 ptr, int len)` or opaque `*void` handles with explicit conversion wrappers.

### 4.2 Target C Calling Conventions

- **Windows x64**: Microsoft x64 ABI (`rcx, rdx, r8, r9` / `xmm0..xmm3`, 32-byte shadow space, 16-byte stack alignment).
- **Linux x64**: System V AMD64 ABI (`rdi, rsi, rdx, rcx, r8, r9` / `xmm0..xmm7`, 16-byte stack alignment).
- **macOS ARM64**: Apple AAPCS64 (`x0..x7` / `d0..d7`, `x8` indirect result, variadic args on stack).
- **Runtime trampoline (`std/ffi`)**: `ffi_call_abi` / `ffi_call_abi_f64` (and `ffiCallAbi` / `ffiCallAbiF64` / `ffiCallInts`) support up to 16 mixed integer/pointer/`f64` arguments following the three platform ABIs above (retaining `ffi_call6` for 6-integer fast calls).

### 4.3 Linker & Symbol Resolution Rules (`link` + CLI `-l`)

当前 v0.1.0 实现（`compiler_zx/native/linker.zx`）的行为：

1. `-L <dir>` 加入库搜索目录，`-l <name>` / 源文件 `link "lib";` 声明要链接的库；找不到库或未解析外部符号报 `E0401`。
2. 对象文件与静态库成员按命令行/导入顺序合并；符号表只记录强符号，**重复强符号报 `E0410`，不会静默覆盖**。
3. 当前没有弱符号/COMDAT 去重，也没有 `.zp` 清单式的传递依赖跟踪或专门的依赖环错误码；模块导入环统一报 `E0107`。
4. 全局初始化按模块加载顺序进行（依赖在 importer 之前）。

> 上面未列出的 C++ 式 COMDAT、弱符号、`.zp` 传递依赖等仍是未来设计目标，不是 v0.1.0 的契约。

## 5. `.zp` Native Package Format (ZPX1)

`.zp` 由 `compiler_zx/native/zp.zx` 生成，`tools/zxpkg pack` 复用同一条路径；`import` 通过 `zp_read_source` 读取。v0.1.0 的实际格式（little-endian `u32` 字段）为：

```text
magic           4 bytes  "ZPX1"
abi_version     u32      当前为 1
target_id       u32
pkg_name_len    u32  + pkg_name bytes (UTF-8)
compiler_ver_len u32 + compiler version string bytes
interface_hash  32 bytes SHA-256(abi_version || target_id || source)
source_len      u32  + source bytes (UTF-8)
obj_len         u32  + native object payload bytes
payload_hash    32 bytes SHA-256(source || obj)
```

- 读取时校验 magic、ABI 版本、字段长度与 `payload_hash`；失败报 `E0108`。
- 当前 `import "pkg/mod"` 的 `.zp` 解析顺序见 [module-loader.md](./module-loader.md)。命中后**只取出源码载荷并重新编译**，不会直接链接包内目标码；因此 `.zp` 也不是独立版本化二进制 ABI 的实现。`linker` 仍可接收显式传入的对象/静态库。
- `interface_hash` 是当前实现的源码级摘要，不是语义接口/导出符号哈希；没有单独的 `.zp` manifest 传递依赖声明。

## 6. DWARF v4 Debugging Contract

With `-g`, `zynxc` emits standard DWARF v4 sections:
- **Linux ELF64**: `.debug_line`, `.debug_info`, `.debug_abbrev`, `.debug_str`, `.eh_frame`
- **Windows PE32+**: DWARF-in-PE sections (`.debug_line`, `.debug_info`, `.debug_abbrev`, `.debug_str`) + `.pdata`/`.xdata` unwind tables
- **macOS Mach-O**: `__DWARF,__debug_line`, `__debug_info`, `__debug_abbrev`, `__debug_str` (or `.dSYM` bundle)

`zxdb` consumes **only** standard DWARF + binary symbol tables (via `lib/zynx_binfmt`) and never depends on internal `zynxc` AST or type tables. Type pretty-printing resolves primarily via canonical DWARF type names/DIE layout; runtime `type_id` is an optional fast-path hint only.
