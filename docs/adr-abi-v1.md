# 架构决策记录 001：Zynx 原生 ABI v1 规范

- **状态**：已接受的设计记录（核心子集已于 Zynx v0.1.0 实现，后续版本持续演进）
- **日期**：2026-12-13
- **范围**：`zynxc`（`windows-x64`、`linux-x64`、`linux-arm64`、`macos-arm64`）、`.zp` 包、DWARF 调试信息、`zxdb`

> **阅读提示**：本记录定义原生 ABI v1 的设计目标。**全部四个原生目标（`windows-x64`、`linux-x64`、`linux-arm64`、`macos-arm64`）的内部参数与返回值传递约定已由 [ADR-002（内部 ABI v2）](./adr-abi-v2.md) 取代**；本文件第 3.1 节保留历史设计记录。实现与本文存在差异时，以 [adr-abi-v2.md](./adr-abi-v2.md)、[grammar.md](./grammar.md)、[design.md](./design.md)、[stdlib.md](./stdlib.md) 与测试为准。第 4 节中的完整 C ABI 互操作仍在演进中：当前编译器校验 `@export("c")` 的 C 外部接口安全签名，直接 `@extern("c")` 仍受已实现库与符号限制；`.zp` 实际为 8 段式 `ZPX1` 预编译优化与压缩格式（见第 5 节）。

## 1. 目的

在引入捕获闭包、`class` 虚表、DWARF 调试符号、静态/动态库链接以及 ZIR/线性扫描寄存器分配优化器之前，Zynx 先冻结 **原生 ABI v1**，以保证：

1. `zynxc`（编译器）、`zxdb`（调试器）与 `.zp`（预编译库）共享同一份二进制契约。
2. ZIR/线性扫描寄存器分配与 DWARF 位置描述不会破坏调用约定或栈展开。
3. C 外部接口边界与 Zynx 内部表示严格隔离。

## 2. 基础类型与复合类型布局

所有受支持的 v1 目标（`windows-x64`、`linux-x64`、`linux-arm64`、`macos-arm64`）均为小端 64 位 LP64/LLP64 平台，Zynx 标量位宽与目标平台无关：

| 类型 | 大小（字节） | 对齐（字节） | 表示方式 |
| --- | ---: | ---: | --- |
| `void` | 0 | 1 | 不占存储空间 |
| `bool` | 1 | 1 | `0` 表示 `false`，`1` 表示 `true` |
| `u8` | 1 | 1 | 无符号 8 位整数 |
| `int` | 8 | 8 | 有符号 64 位二进制补码（`i64`） |
| `float` | 8 | 8 | IEEE 754 `f64` |
| `*T` | 8 | 8 | 裸 64 位地址（`0` 表示 `null`） |
| `str` | 16 | 8 | `{ *u8 ptr @ 0, int len @ 8 }`（UTF-8 字节切片） |
| `[]T` | 24 | 8 | `{ *T ptr @ 0, int len @ 8, int cap @ 16 }` |
| `any` | 24 | 8 | `{ int tag @ 0, payload @ 8..24 }`（`tag`：`0=int, 1=u8, 2=float, 3=bool, 4=str`；`str` 载荷占用偏移 8 起的 16 字节） |
| 裸函数指针 `fn(...) => R` | 8 | 8 | 直接代码指针（无捕获环境） |
| 捕获闭包 `Fn(...) => R` | 16 | 8 | 胖指针 `{ *void fn_ptr @ 0, *void env_ptr @ 8 }` |
| `interface I` | 16 | 8 | 胖指针 `{ *void data_ptr @ 0, *void itable_ptr @ 8 }` |
| `struct` | 按 C 对齐之和 | 字段最大对齐值 | 字段按声明顺序排列，末尾填充至结构体对齐值 |
| `enum` | 有载荷时 `align_up(payload_off + max_payload, align)`；无载荷时 4 | `max(4, payload_align)` | 32 位 `tag` @ 0；载荷 @ `align_up(4, payload_align)`；无载荷时大小为 4 |
| 元组 `(T0, T1, ...)` | 按 C 对齐之和 | 元素最大对齐值 | 布局规则与匿名 `struct` 相同 |

## 3. Zynx 内部调用约定（ABI v1）

### 3.1 栈帧与栈规范

- **保留帧指针**：每个 Zynx 函数均建立标准栈帧（x86-64 为 `push rbp; mov rbp, rsp`；ARM64 为 `stp x29, x30, [sp, #-16]!; mov x29, sp`），以便在完整 `.eh_frame`/`.pdata` 展开信息解码之前即可按帧指针回溯。
- **栈对齐**：每个 `call` / `bl` 调用点处，`rsp` / `sp` 必须保持 16 字节对齐。
- **参数传递**：
  - 每个参数在调用方传出参数区占用按 8 字节对齐的槽位（自 `[rbp + 16]` / `[x29 + 16]` 向上递增）。
  - 复合类型（`str`、`[]T`、`struct`、`enum`、元组、`any`、`class` 值、捕获 `Fn`）按调用方栈顺序内联占用 `align_up(size, 8)` 字节。
  - **隐藏返回指针（`sret`）**：若返回类型大小 `> 8` 字节（即非标量），调用方分配返回槽，并将其地址作为**第一个**隐藏栈参数放在 `[rbp + 16]` / `[x29 + 16]`；用户参数从 `+24` 开始。被调用方将返回值写入 `*sret`，并在 `rax` / `x0` 中返回 `sret`。
  - **标量返回（`<= 8` 字节）**：通过 `rax`（x86-64）或 `x0`（ARM64）返回（ABI v1 中 `float` 以原始 IEEE-754 位模式经 `rax`/`x0` 返回）。
- **ZIR/线性扫描寄存器分配兼容性**：一旦寄存器分配器使用非易失寄存器，必须严格保存被调用方保存寄存器（Linux/Win64 的 `rbx`、`r12..r15`，Win64 另含 `rsi`、`rdi`；ARM64 的 `x19..x28`）。

### 3.2 裸函数指针 `fn` 与捕获闭包 `Fn`

Zynx **显式区分**无捕获函数指针与捕获闭包：

1. **裸函数指针**（`fn(A) => B`，8 字节）：
   - 保存直接指令地址。
   - 零堆分配，可直接比较（`f == g`），也可直接作为 `@extern("c")` 回调传入（签名符合外部接口安全约束时经 C ABI 跳板）。对 `@export("c") pub` 函数取裸 `fn` 指针时，解析为生成的 C ABI 包装入口（`xg_export_c_label` / `ag_export_c_label`），该入口保存被调用方保存的通用寄存器（以及 Win64 的 `XMM6..XMM15` / AAPCS64 的 `D8..D15`）并转发寄存器与栈参数。
   - 无捕获 Lambda 可隐式转换为裸 `fn`，也可隐式转换为捕获 `Fn`（此时 `env_ptr = null`）。
2. **捕获闭包**（`Fn(A) => B`，16 字节）：
   - 布局：`{ *void fn_ptr @ 0, *void env_ptr @ 8 }`。
   - 跳板调用约定：`env_ptr` 作为隐式第一个参数传入（若有 `sret`，紧跟 `sret` 之后、用户参数之前）。
   - **环境所有权**：带引用计数堆头 `{ int rc @ 0, *void drop_fn @ 8, <捕获字段 @ 16..> }`：
     - 直接传给同步被调用方的非逃逸闭包可采用栈分配（`rc = 0` 哨兵，无堆释放）。
     - 逃逸闭包分配堆环境（`rc = 1`）；拷贝时递增 `rc`，作用域退出时递减 `rc`，当 `rc == 0` 时调用 `drop_fn(env_ptr)`。
     - 逃逸的可变捕获装箱为共享堆单元 `{ int rc @ 0, T value @ 8 }`（多线程共享时升级为原子 `rc` 或显式同步）。
   - **禁止**捕获 `Fn` 跨越 `@extern("c")` / `@export("c")` 边界（报 `E0225`）。

## 4. C ABI 互操作（`@extern("c")` / `@export("c") pub`）

### 4.1 外部接口安全类型子集

仅下列类型可跨越 `@extern("c")` 或 `@export("c") pub` 边界：

- `void`、`bool`、`u8`、`int`（C `int64_t`）、`float`（C `double`）
- 裸指针 `*T`（其中 `T` 为安全类型或不透明类型）
- 所有字段均为安全类型的 `@repr(C) struct`
- 参数与返回类型均为安全类型的裸函数指针 `fn(...) => R`

以下类型在 C ABI 声明上会在**编译期直接拒绝**（`E0225`）：

- `str`、`[]T`、`any`、带载荷 `enum`、元组、`class`、`interface`、捕获 `Fn`。
- 调用方应通过 `(*u8 ptr, int len)` 或不透明 `*void` 句柄传递 C 缓冲区，并编写显式转换包装函数。

### 4.2 目标平台 C 调用约定

- **Windows x64**：Microsoft x64 ABI（`rcx, rdx, r8, r9` / `xmm0..xmm3`，32 字节影子空间，16 字节栈对齐）。
- **Linux x64**：System V AMD64 ABI（`rdi, rsi, rdx, rcx, r8, r9` / `xmm0..xmm7`，16 字节栈对齐）。
- **Linux ARM64 / macOS ARM64**：AAPCS64 / Apple AAPCS64（`x0..x7` / `d0..d7`，`x8` 间接结果，macOS 变参走栈）。
- **运行时跳板（`std/sys/ffi`）**：`ffi_call_abi` / `ffi_call_abi_f64`（及 `ffiCallAbi` / `ffiCallAbiF64` / `ffiCallInts`）支持最多 16 个混合整数/指针/`f64` 参数，遵循上述平台 ABI（同时保留 6 整数快速调用 `ffi_call6`）。

### 4.3 链接器与符号解析规则（`link` 与 CLI `-l`）

当前实现（`compiler_zx/native/linker.zx`）的行为如下：

1. `-L <dir>` 加入库搜索目录，`-l <name>` / 源文件 `link "lib";` 声明要链接的库；找不到库或存在未解析外部符号时报 `E0401`。
2. 对象文件与静态库成员按命令行/导入顺序合并；符号表只记录强符号，**重复强符号报 `E0410`，不会静默覆盖**。
3. 当前没有弱符号/COMDAT 去重，也没有 `.zp` 清单式的传递依赖跟踪或专门的依赖环错误码；模块导入环统一报 `E0107`。
4. 全局初始化按模块加载顺序进行（依赖在导入方之前）。

> 上述未列出的 C++ 式 COMDAT、弱符号、`.zp` 传递依赖等仍属未来设计目标，并非当前契约。

## 5. `.zp` 原生包格式（8 段式 `ZPX1`）

`.zp` 由 `compiler_zx/native/zp.zx` 与 `ast_bin.zx` 生成，`tools/zxpkg pack` 复用 `zynxc build --lib=zp`。测试版已原地升级为 8 段式 **预编译优化 + 范式哈夫曼树压缩 + 1%–10% 里德-所罗门恢复记录** 格式（不保留旧未压缩明文格式兼容）：

```text
1. 魔术字          4B   "ZPX1"
2. 元信息          abi_version=1, target_id=0, flags, codec=1(ZHF1),
                   pkg_name, pkg_version, comp_ver, iface/data 原始与压缩长度
3. 头扩展字段      ext_count: u32 + TLV(tag, len, value)*  (critical=0x80000000)
4. 显式接口声明表  ZHF1 独立压缩流 -> "ZXI1" + 字符串池 + 导出 pub API 签名表
5. 数据            ZHF1 压缩分块流 -> tag=1: "ZXB1" (opt.zx 优化后二进制 AST，ULEB128/ZigZag 变长整型)
                                   -> tag=2: 可选 "ZXA1" 源码归档 (--with-source)
6. 校验区          "ZXC1" + 三重 SHA-256(integrity/interface/raw_data)
                   + RS-GF256 交错恢复记录 (recovery_pct=1..10, 默认 5%, rs_k=200, rs_p=2*pct)
                   + header_crc32 (校验 ZXC1 元头自身)
7. 尾扩展字段      tail_ext_count: u32 + TLV* (位于主摘要之外，预留签名/SBOM)
8. 文件结尾声明    定长 28B: check_off(u64), tail_ext_off(u64), total_size(u64), "ZPE1"
```

- 流水线：`源代码 -> 解析/async_lower/sema -> opt.zx 包级优化（默认 -O2，prune_fns=false，禁跨包/std 内联）-> ZXI1 + ZXB1 -> ZHF1 哈夫曼压缩 -> ZXC1（SHA-256 + RS-GF256）-> ZPE1`。
- 读取时先校定长 `28B` `ZPE1` 文件结尾声明、`total_size`、`ZXC1` CRC-32 与三重 SHA-256，再解压校验 `ZHF1`（Kraft 满树等式 / 零填充位）；旧未压缩包直接报 `E0108`（提示重新 `zxpkg pack`）。
- 消费端加载 `ZXB1` 直接注入 AST arena，跳过词法与语法分析；默认不附带明文源码（仅 `--with-source` 附加压缩 `ZXA1`），纯 `ZXB1` 包由 `zxpkg import` 原子存入 `deps/<name>/<name>.zp`（三层级规则见 [module-loader.md](./module-loader.md)）。
- 损坏时可通过 `zxpkg repair <damaged.zp> [-o <out.zp>]` 或 `zxpkg import --auto-repair` 利用交错 `RS-GF256` 恢复记录修复（修复后必须重验 `integrity_sha256` 方才采纳）。

## 6. DWARF v4 调试契约

启用 `-g` 时，`zynxc` 输出标准 DWARF v4 段：

- **Linux ELF64**：`.debug_line`、`.debug_info`、`.debug_abbrev`、`.debug_str`、`.eh_frame`
- **Windows PE32+**：PE 内嵌 DWARF 段（`.debug_line`、`.debug_info`、`.debug_abbrev`、`.debug_str`）+ `.pdata`/`.xdata` 展开表
- **macOS Mach-O**：`__DWARF,__debug_line`、`__debug_info`、`__debug_abbrev`、`__debug_str`（或 `.dSYM` 调试包）

`zxdb` **仅**消费标准 DWARF 与二进制符号表（经由 `lib/zynx_binfmt`），绝不依赖 `zynxc` 内部 AST 或类型表。类型美观打印主要依据规范 DWARF 类型名与 DIE 布局解析；运行时 `type_id` 仅作为可选快速路径提示。
