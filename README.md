# Zynx

[中文](README.md) | [English](README.en.md)

**Zynx**（`/zɪŋks/`）是一门无 GC 的静态编译系统编程语言。它面向需要**直接控制内存与布局、快速产出独立原生二进制、并且不想维护重型跨平台构建链**的场景（命令行工具、系统守护进程、底层库与网络原语）。

- **文件后缀**：`.zx`（源码） · `.zm`（清单 `zynx.zm` / `mod.zm` / `std.zm`） · `.zp`（离线库包）
- **当前版本**：`v0.7.1`（编译器与配套工具以 `zynxc` 为核心，详见 [CLI 与配套工具](#cli-与配套工具)）

---

## 它解决什么问题

写底层原生程序时，开发者通常要在三件事之间做取舍：

1. **构建与跨平台分发成本**：用 C/C++/Rust 面向 Windows、Linux、macOS 分发一个小工具，往往需要安装数百 MB 到数 GB 的 SDK、LLVM、MSVC/MinGW、Xcode 命令行工具及交叉 sysroot。
2. **控制力与日常安全性**：C 简单直接、产物小，但缺少泛型、代数错误类型、作用域清理、默认边界检查和现代模块系统；Go 简化了工程和分发，但带有 GC，难以表达裸内存与 C ABI 布局。
3. **语法负担与编译速度**：Rust 提供强内存安全保证，但在无需所有权证明的系统工具或原型上，借用检查和编译耗时成本较高。

Zynx 选择的是一个更窄但清晰的折中点：

| 对比维度 | C | Rust | Go | Zynx |
| --- | --- | --- | --- | --- |
| 内存与布局控制 | 手动管理，无 GC | 手动 / 所有权，无 GC | GC | 手动管理（裸 `*T`、`@repr(C)`、`alloc`/`free`/`delete`），无 GC |
| 默认安全检查 | 无 | 编译期借用 + 运行时检查 | 运行时检查 | 切片/字符串越界与除零/溢出陷阱默认开启（`--unchecked` 关闭）；裸指针遵循 C 语义、不检查 |
| 抽象与错误处理 | 宏 / 返回码 | 泛型 / `Result` / `?` | 泛型 / 多返回值 | 单态化泛型、`Option`/`Result`/`try`、`defer`/RAII、`class`/`interface`、闭包 `Fn` |
| 交叉编译外部依赖 | 需交叉编译器与 sysroot | 需对应 target 工具链与链接器 | 内置交叉编译（无 CGO） | 单一 `zynxc` 可执行文件直接输出 Win64 / Linux x64 / Linux ARM64 / macOS ARM64，无需外部 `cc`/`as`/`ld`/`codesign` |
| 运行时形态 | 依赖 libc / CRT | 依赖 libc / CRT | 内嵌 GC 运行时 | 无 GC；目标产物直接对接各平台基础系统接口 |
| 适合场景 | 全量底层生态 | 高安全复杂系统 | 高并发网络服务 | 轻量跨平台系统工具、底层库、可复现构建场景 |

> **边界说明**：Zynx **不是** Rust 的内存安全替代品（没有借用检查器，裸 `*T` 悬垂与越界不会拦截，`delete` 静态检查为保守 `may-be-freed`、不含别名追踪），也不是面向 Web/业务后端的全能生态语言；`std/` 刻意保持克制（不内置 HTTP/DNS/TLS 客户端）。

---

## 核心设计特点

- **开箱即用的四端交叉编译与可复现构建**：单个 `zynxc` 二进制（约 4 MB，实测体积见 [docs/performance.md](docs/performance.md)）内置 x86-64 与 ARM64 后端，全部四个目标统一采用基于寄存器的 **内部 ABI v2**（见 [docs/adr-abi-v2.md](docs/adr-abi-v2.md)）。ELF64 与 Mach-O 默认确定性输出；PE32+/COFF 的 `TimeDateStamp` 默认写入当前 Unix 墙钟秒数，传入 `--reproducible` 后归零以产出字节一致的可复现二进制。优化等级支持 `-O0`（默认关闭）、`-O1`、`-O`/`-O2`（含 `os_id()`/`arch_id()` 目标检查折叠与死分支裁剪、可执行产物裁剪未引用的 `@export("c")`、PE 全零 `.data` 按 BSS 输出及 x64 `.rodata` GC）与 `-O3`（`-g` 自动降级为 `-O0`）。
- **直连平台基础接口与显式边界**：
  - **Windows x64（PE32+）**：默认可执行文件仅**静态导入 `kernel32.dll`**（无 MSVC/MinGW CRT），启用 `DYNAMIC_BASE | HIGH_ENTROPY_VA` ASLR（含 `.reloc` 节），全零 `.data` 段以 BSS 输出（不占磁盘字节）。控制台与路径 UTF-8 通过运行时主动调用 `SetConsoleCP(65001)` / `SetConsoleOutputCP(65001)` 并经 `MultiByteToWideChar` / `WideCharToMultiByte` 转接 `*W` API 实现（旧版控制台仍取决于终端字体与系统代码页支持）；`ws2_32.dll` 等扩展库通过 `std/sys/ffi`（`LoadLibraryW`）按需动态加载。
  - **Linux x64（静态 ELF64）**：**不依赖 libc 与 `ld-linux`**，包含非可执行 `PT_GNU_STACK`，直接通过 x86-64 Linux `syscall` 调用内核接口。这意味着：`std/net/net` 在 Linux 上直接走 `syscall`（`AF_INET` TCP/UDP 与 `AF_PACKET` L2），**不依赖 `dl_open`**；但在静态 ELF64 下，`std/sys/ffi` 的 `dl_open`/`dl_sym` **无法加载共享库**（返回 `null`，`dl_error()` 说明原因，仅 `ffi_call6` 可用于进程内函数指针）。另外，裸 `syscall` 面向标准 Linux x86-64 ABI，没有 glibc/musl 适配层，在启用严格 seccomp 或非标准 ABI 的容器环境中需放行相应系统调用。
  - **Linux ARM64（静态 ELF64）**：输出 `EM_AARCH64` 静态 ELF64，默认 `64 KiB` 页对齐（可通过 `--page-size 4096|16384|65536` 调整），含非可执行 `PT_GNU_STACK`，**不依赖 libc 与 `ld-linux`**，直接通过 `linux_syscall6`（`asm-generic` 系统调用号）与 `vDSO DT_GNU_HASH` 对接内核接口。与 Linux x64 相同，`std/net/net` 直连 `syscall`，而 `std/sys/ffi` 的 `dl_open`/`dl_sym` 无法动态加载共享库。
  - **macOS ARM64（Mach-O）**：生成 16 KiB 页对齐的 Mach-O（`LC_DYLD_CHAINED_FIXUPS` 与内置 SHA-256 ad-hoc `LC_CODE_SIGNATURE`），仅链接 `/usr/lib/libSystem.B.dylib`；`std/net/net` 通过 `std/sys/ffi`（`dlopen`/`dlsym`）解析 `libSystem` 符号。
  - **WebAssembly（`wasm32-browser` / `wasm32-wasi`）**：直接生成零依赖 `.wasm` 模块与自托管 `zynxc.wasm`（达成 `gen2 == gen3` 不动点，支持 `TypeInfo`/`EX_IS`、虚表、异常安全陷阱退出码 `101` 与 `Result` `main`），配套 `web/` 宿主运行时（`zynx-host.mjs`、`zynx-run.mjs` 与 Web Worker `playground/`，支持模块缓存、停止/超时、`#code=` 分享与嵌入模式）。
  - **纯 32 位原生目标**：新增 `windows-x86`（PE32 `0x014C`，已通过 WOW64 实机 `gen1 == gen2 == gen3` 自举不动点、全部 7 个工具构建、49 项运行测试、`@asm("x86")` 实跑及 `zxdb run` 断点调试）、`linux-x86`（静态 ELF32 `EM_386`，已在 Debian 13 `x86_64` `CONFIG_IA32_EMULATION=y` 通过 `clone`/`futex` 线程、自举不动点与 `zxtest --opt --binfmt-verify` 214/0）、`linux-arm`（静态 ELF32 `EM_ARM` EABI5 硬浮点，已补齐 `clone`/`futex` 线程、`run_capture`、`ffi`/`dl`、OOP RTTI、`Result` `main`、`try`/`defer` 与 64 位浮点转换）与 `windows-arm`（Thumb-2 PE32 `0x01C4`，含 `IMAGE_REL_BASED_THUMB_MOV32` 重定位与入口 LSB=1 标记）；已支持 `@asm("x86")` 与 `@asm("arm")`（A32/T32），其中 `linux-x86`/`linux-arm`/`windows-arm` 的新运行时及 `@asm` 交叉产物已完成结构与 DWARF 校验，待对应原生宿主或 QEMU/CI 实机运行。32 位 `stage0` 锚点基线为 `v0.7.0`（见 `bootstrap/README.md`）。
- **可独立更新和校验的外置 `std/`**：控制台格式化、泛型容器、文件/进程、并发、网络、正则、字符集与国际化等均在 `std/` 目录中以纯 Zynx 源码实现，无需重编编译器即可查阅、审计或升级。搜索顺序、`.zm` 清单、隐式 Prelude 与 `std_hash` 校验边界统一见 [docs/module-loader.md](docs/module-loader.md)。
- **贴近 C 的掌控 + 现代系统语言人体工学**：
  - 43 个关键字覆盖定宽数值（`i8`/`i16`/`i32`/`u16`/`u32`/`u64`/`f32`，别名 `i64`/`f64`）、`@repr(C)`、裸指针 `*T`、切片 `[]T`、带载荷 `enum` 与穷尽 `match`、元组多返回值与解构 `val (a, b) = ...;`、编译期单态化泛型、`class`/`interface`、捕获闭包 `Fn`、变长参数 `...T`、`any` 动态箱、默认与命名参数、`this` 接收者扩展、后缀 `!!` 解包、多行 raw 字符串（`r"..."`/`r#"..."#`）与 `\uXXXX`/`\u{H...}` Unicode 转义、Rust/C 双风格 `import` 与 `mod.zm` 目录聚合（底层经三阶段非递归导入规划与缓存，默认保守裁剪未引用伞模块子项，可用 `--no-import-opt` 关闭或 `--import-plan` 查看）、上下文 `async fn`/`.await`、无限制 MSVC 风格内联汇编块 `@asm("x64"|"arm64"|"x86"|"arm") { ... }` 与 `@error("EUXXX", "msg");`。
  - 正常返回与 `try` 传播沿词法作用域按 LIFO 执行 `defer` 与 RAII 析构；运行时安全陷阱（退出码 **101**）与 `panic`（退出码 **1**）**不做栈展开**。
  - 可选 `--strict` 模式禁止隐式变量声明（`E0243`）；静态安全检查拦截局部明显重复释放（`E0244`）、释放后使用（`E0245`）、移动后使用（`E0252`，含运行时 drop flag）、返回局部变量地址（`E0253`）与逃逸裸 `this` 捕获（`E0254`）。
  - 离线库包格式已升级为 8 段式 `ZPX1`（`ZXB1` 预编译优化 AST、`ZXI1` 接口表、非关键 TLV `ZXD1` 依赖元数据、`ZHF1` 压缩、`ZXC1` 三重 SHA-256 与 1%–10% `RS-GF256` 恢复记录、`ZPE1` 文件尾），支持项目/用户/全局三层级安装、SemVer 范围完整性校验（`zxpkg deps`）与缺依赖阻断回滚。
  - 编码风格鼓励渐进式 `camelCase` 并保留 C 式自由（见 [docs/style.md](docs/style.md) 与 [docs/comments.md](docs/comments.md)）。
- **可复现构建与信任链**：日常构建从锁定的 `bootstrap/stage0/` 执行三阶段不动点校验，无需安装 Rust 或 C 编译器；必要时可通过 `scripts/ddc_check.sh` 与独立归档的 Rust 种子仓库 [`Zynx-Seed`](https://github.com/Zynx-Projects/Seed.git) 做 DDC 交叉核对。

---

## 语言速览

```zynx
import "std/io/console";

interface Scorable {
    fn bonus() => int;
}

class User : Scorable {
    pub str name;
    private int base_score;

    pub User(str name, int base_score) {
        this.name = name;
        this.base_score = base_score;
    }

    pub fn bonus() => int {
        return this.base_score + 10;
    }
}

fn main() => int {
    str who = input("Name: ");
    User u = User("Zynx " + who, 32);
    int factor = 2;
    Fn(int) => int scale = (int x) => int => x * factor;

    printf("Hello, {}! score = {}\n", u.name, scale(u.bonus()));
    return 0;
}
```
> 输入 `World` 时输出：`Hello, Zynx World! score = 84`。

---

## 快速开始

### 环境要求

- **支持的主机**：Windows x64、Linux x64、macOS Apple Silicon（ARM64）。其他主机不会静默回退，需显式传 `--target` 交叉编译；`run` 仅执行本机目标。
- **构建依赖**：无需 Rust 或 C 编译器。`bootstrap/stage0/` 下的二进制被 `.gitignore` 忽略、不随仓库提交，首次从源码构建请先从 Release 下载 `stage0-zynxc-<target>` 放入 `bootstrap/stage0/zynxc-<target>`（Windows 加 `.exe`），或通过 `--stage0 <path>` / `ZYNX_STAGE0=<path>` 指定；脚本会按 `bootstrap/bootstrap.lock` 校验 SHA-256。
- **可选种子核对**：仅在运行 `scripts/ddc_check.sh` 或维护归档种子时需要 Rust stable 与另行检出的 [`Zynx-Seed`](https://github.com/Zynx-Projects/Seed.git)。

### 1. 从源码构建编译器

```powershell
# Windows
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/bootstrap_selfhosted.ps1

# Linux / macOS
bash scripts/bootstrap_selfhosted.sh
```

脚本会执行 `stage0 → zynxc_1 → zynxc_2 == zynxc_3` 并运行验收套件，全部通过后才发布到 `target/bootstrap-native/zynxc`（Windows 为 `zynxc.exe`），失败不会覆盖上一版。`scripts/bootstrap_native.{sh,ps1}` 为同义转发包装。

### 2. 运行与交叉编译

```powershell
# 编译并运行本机示例
.\target\bootstrap-native\zynxc.exe run tests/hello.zx
.\target\bootstrap-native\zynxc.exe run tests/console_demo.zx

# 任意受支持主机上均可直接交叉编译四端产物（加 -O 启用优化，默认关闭）
.\target\bootstrap-native\zynxc.exe build --target windows-x64 tests/hello.zx -o hello_win.exe
.\target\bootstrap-native\zynxc.exe build --target linux-x64 tests/hello.zx -o hello_linux
./target/bootstrap-native/zynxc build --target linux-arm64 tests/hello.zx -o hello_linux_arm64
./target/bootstrap-native/zynxc build --target macos-arm64 tests/hello.zx -o hello_macos
```

---

## 标准库模块

标准库以纯 Zynx 源码位于 `std/`，共 38 个 `.zx` 模块、11 个 `.zm` 清单（`std.zm` + 10 个分类目录 `mod.zm`），通过 `import "std/<分类>/<名称>";`、Rust 风格路径分组或目录 `mod.zm` 聚合按需导入（用户源码中的旧扁平路径兼容但发出 `W0108` 弃用警告，`std/` 内部豁免）。默认会自动注入 `std/core/{mem,option,result}` 隐式 Prelude（用户同名定义静默优先，可通过 `--no-prelude` 或 `ZYNX_NO_PRELUDE=1` 关闭）。完整语义、所有权与平台矩阵见 [docs/stdlib.md](docs/stdlib.md)，查找规则、三阶段导入优化与 `std_hash` 校验边界只以 [docs/module-loader.md](docs/module-loader.md) 为准。

```text
import std::{math as m, sys::os, text::string, time};
import "std/core";
import "std/core" as { mem as cm, result };
```

| 模块 | 导入写法 | 主要能力 |
| --- | --- | --- |
| **控制台 I/O** | `import "std/io/console";` | `printf`（推荐）、`println`、`eprintln`、`print`、`eprint`、`input`、`read_line`、`read_byte` |
| **文件与目录** | `import "std/io/fs";` / `import "std/io/dir";` | `read_file`、`try_read_file`、`write_file`、`append_file`、`file_exists`、`file_size`、`mkdir_all`、`read_dir`、`remove_dir_all`、`getcwd`、`chdir` |
| **内存、区域分配与路径** | `import "std/core/mem";` / `import "std/core/arena";` / `import "std/core/rc";` / `import "std/io/path";` | `alloc`/`realloc_bytes`/`copy_bytes`/`free`/`str_free`、泛型封装（`allocArray<T>`、`allocZeroed<T>`、`allocBytesAligned`、`sliceFromParts<T>`、`swapRaw<T>`）、RAII `Arena`、库级 `Rc<T>`/`Arc<T>`、`path_*` |
| **系统、环境、进程与时间** | `import "std/sys/os";` / `import "std/sys/sys";` / `import "std/sys/process";` / `import "std/time/time";` / `import "std/time/tzdata";` | `os_id`、`arch_id`、`arg_count`、`arg_get`、`env_get`、`panicCode`；`setEnv`/`unsetEnv`/`listEnv`、`pid`/`ppid`/`cpuCount`/`pageSize`/`hostname`/`username`/`homeDir`/`tempDir`/`currentExePath`/`isTty`；`run_cmd`、`run_capture`、`ProcessOutput`/`runProcessInto`；`clock_monotonic_ns`/`monotonicNs`/`wallClock*`/`Duration`/`TimeZone`/TZif v1–v3/ISO tokens/`parseRfc3339` |
| **并发与异步** | `import "std/sync/sync";` / `import "std/sync/thread";` / `import "std/sync/async";` | `AtomicInt`、`Mutex`、RAII `Lock`、`WaitGroup`、`spawn_thread`/`join_thread`、`Channel<T>`、`Reactor`、协作式 `Executor` |
| **容器、排序、数学与作用域** | `import "std/core/option";` / `import "std/core/result";` / `import "std/collections/vec";` / `import "std/collections/collections";` / `import "std/collections/sort";` / `import "std/text/string";` / `import "std/math/math";` / `import "std/core/scope";` | 泛型 `Option<T>`、`Result<T, E>`、RAII `Vec<T>`（含 `asSlice`）/`String`/`StringBuilder`/`Deque<T>`/`RingBuf<T>`/`BitSet`/`HashMap<K, V>`、`sort<T>`/`sortBy`/`stableSortBy`/`binarySearchBy`（兼容 move-only RAII）、字符串工具（`split`/`join`/`replace`/`parseInt`/`parseFloat`/`formatFloat`/`cmpStr`）、IEEE-754 基础数学（`sin`/`cos`/`tan`/`atan*`/`exp`/`log*`/`pow`/`floor`/`ceil`/`round`/`fmod`/`isnan`/`isinf`）、作用域函数 `let`/`also`/`run` |
| **正则、字符集与国际化** | `import "std/text/regex";` / `import "std/text/charset";` / `import "std/text/charset_tables";` / `import "std/text/i18n";` / `import "std/text/i18n_data";` | 线性时间 Thompson NFA / Pike VM 正则（免疫 ReDoS）；UTF-8/16/32、ISO-8859-1/5/9/15、Windows-1251/1252 与 GB18030 四字节算法区转码；BCP 47 `Locale`、`MessageCatalog`、CLDR 复数规则与 41 套常用地区档案 |
| **FFI** | `import "std/sys/ffi";` | `dl_open`/`dl_sym`/`dl_close`/`dl_error`/`openLibResult`/`loadSymResult`/`ffi_call6`/`ffi_call_abi`/`ffi_call_abi_f64`（及 `ffiCallAbi*`/`ffiCallInts`）。**平台限制**：Windows 走 `LoadLibraryW`，macOS 走 `dlopen`；Linux x64 / ARM64 静态 ELF64 无动态链接器，`dl_open`/`dl_sym` 返回 `null` 并通过 `dl_error()` 说明原因，`ffi_call6`/`ffi_call_abi*` 仅可用于进程内指针 |
| **基础网络与地址工具** | `import "std/net/net";` / `import "std/sync/poll";` | C/S TCP/UDP（`TcpListener`/`TcpStream`/`UdpSocket`、`tcpConnectTimeout`、超时/非阻塞、`pollFds`/`pollOne`）、IPv4/IPv6/`IpAddr`/CIDR/`SocketAddr`/MAC 格式化与分类谓词，以及二层原语（`MacAddr`/`EthHeader`/`ifaceIndex`/`ifaceMacAddr`/`L2Socket`）。Windows 运行时动态加载 `ws2_32.dll`（无内置原始 L2，需 Npcap/NDIS）；Linux x64 / ARM64 直接走 `syscall`（**不经过 `dl_open`**，`AF_INET` + `AF_PACKET`）；macOS 经 `std/sys/ffi` 解析 `libSystem.B.dylib`（含 `__fcntl`/`__ioctl` 与 BPF L2）。不做 DNS/HTTP 扩张 |
| **熵源与随机** | `import "std/math/entropy";` / `import "std/math/rand";` | 跨平台 OS 硬件熵源 `std/math/entropy`；独立通用 PRNG `std/math/rand`（`SplitMix64`、`Xoshiro256**`、`deviceRandom*`） |
| **JSON / 调试 / 性能** | `import "std/text/json";` / `import "std/diag/prof";` / `import "std/diag/dbg";` | JSON 解析与序列化、`ZPROF1` 追踪记录器、调试辅助原语（供 `zxdb` 使用） |
| **I/O 门面** | `import "std/io/io";` | 同时导出 `std/io/console` 与 `std/io/fs`，并提供 `readTextInto`/`writeText`/`appendText`（`Result<int, IoError>`） |

> **已迁出与已清理项**：`std/crypto`（→ `zx-crypto`）、`std/math/math` 中的 `Complex`/`Matrix`（→ `zx-matrix`）与 `std/net/net` 中的 `HttpRequestLine`/`parseHttpRequestLine`（→ `zx-http`）已迁至官方包仓库 `Zynx-Packages`；旧非泛型/弃用 API（`OptionInt`、`ResultInt`、`ResultStr`、`IntList`、`StrIntMap`、`IntChannel`、`lastDlError`）已从 `std/` 移除（详见 [docs/stdlib.md](docs/stdlib.md) 与 [docs/roadmap-v07-migration.md](docs/roadmap-v07-migration.md)）。

用户本地模块支持 `.zx` 与目录模块 `mod.zm`（如 `import "./utils";`），可在 `zynx.zm` 中用 `dep <别名> "<目录>";` 声明依赖。

---

## CLI 与配套工具

```text
zynxc build   [--std-dir <dir>] [--target <name>] [--diag=short] [--no-import-opt] [--import-plan] ... <file.zx|file.zm> [-o <out>]
zynxc run     [--std-dir <dir>] [--target <name>] [--diag=short] ... <file.zx|file.zm> [-- <args...>]
zynxc lex     <file.zx>
zynxc parse   <file.zx>
zynxc explain <code>
zynxc --help | --version

# 随发行版附带的 6 个配套工具
zxtest  --zynxc <bin> --std-dir <dir> --root <dir> [--opt] [--binfmt-verify] [--fixed-point]  # 测试运行器（含 doctest、格式门禁与可选三阶段不动点）
zxtest  --verify-binfmt [-q] [--allow-no-gnu-stack] [--allow-no-aslr] <file...>               # 纯 Zynx 二进制与 .zp 格式校验
zxfmt   [--write|--check|--verify] [--recursive|-r] <path...>                                 # 无损 CST 源码格式化（支持多路径与目录递归）
zxdoc   [--check|--deny-missing|--check-markers] <path> [-o <dir>]                            # API 文档提取与标记检查
zxdb    inspect|symbols|addr2line|run|dap ...                                                 # DWARF v4 调试器与 DAP 服务端
zxprof  chrome|flamegraph|summary <trace.zprof>                                               # Chrome Trace / FlameGraph 分析器
zxpkg   pack|install|import|uninstall|deps|inspect|repair|verify|list|init|build|lock ...     # 离线本地 .zp 库包工具（含 ZXD1 依赖完整性分析、SemVer 范围检查与缺依赖阻断回滚，无网络功能）
```

> 注：输入文件须显式带 `.zx` 或 `.zm` 后缀，否则按未知命令报错（退出码 `2`）。`run` 仅允许本机目标，通过 `-- <args...>` 转发用户程序参数（当前不接受 `--strict`/`--unchecked`）。优化等级默认 `-O0`（`-O` 等价于 `-O2`），`-g` 会自动降级回 `-O0`。PE32+/COFF 输出需可复现构建时请传入 `--reproducible`。

| 退出码 | 含义 |
| --- | --- |
| `0` | 成功 |
| `1` | 词法、语法、模块加载、语义或代码生成诊断错误 |
| `2` | 命令行参数错误，或主机/目标组合不受支持 |
| `3` | 输入读取或输出写入失败 |

---

## 文档导航

| 文档 | 说明 |
| --- | --- |
| [形式文法参考](docs/grammar.md) | 43 个关键字、运算符优先级与完整 EBNF 文法 |
| [编译器架构与设计](docs/design.md) | 编译管线、x86-64/ARM64 后端、PE32+/ELF64/Mach-O、错误码与确定性设计 |
| [标准库契约](docs/stdlib.md) | 错误/所有权/平台能力矩阵与已知限制 |
| [模块加载器规范](docs/module-loader.md) | `std/` 查找顺序、`.zm` 清单与 `std_hash` 信任边界（SSOT） |
| [运行时安全语义](docs/runtime-semantics.md) | 越界/除零/溢出陷阱、`--unchecked` 与 panic 行为 |
| [命名与代码风格规范](docs/style.md) | 命名约定、L0–L2 分层与 C 式编写自由边界 |
| [注释规范与 `zxdoc`](docs/comments.md) | `//!`/`///` 文档注释、工程标记与工具协作 |
| [ABI / 对象模型 / 泛型 ADR](docs/adr-abi-v2.md) | [ABI v2（当前生效）](docs/adr-abi-v2.md) · [ABI v1](docs/adr-abi-v1.md) · [对象模型](docs/adr-object-model.md) · [泛型类型](docs/adr-generic-types.md) · [泛型约束](docs/adr-generic-constraints.md) |
| [异步与 ZIR 优化器 ADR](docs/adr-async-await.md) | [`async`/`await` 状态机](docs/adr-async-await.md) · [ZIR SSA 优化器](docs/adr-zir-optimizer.md) |
| [发布规范与迁移指南](docs/release.md) | [SemVer 与发布流程](docs/release.md) · [v0.7 迁移说明](docs/roadmap-v07-migration.md) · [变更日志](CHANGELOG.md) |
| [性能基线](docs/performance.md) | 可复现测量记录与优化决策 |

---

## 目录结构

```text
.
├── bootstrap/             # stage0 锁定清单（bootstrap.lock）与再生说明（二进制不随仓库提交，需从 Release 下载）
├── compiler_zx/           # 编译器源码（zynx.zm + core/diag/lexer/ast/parser/sema/async_lower/import_plan/module/opt/zir/inline_asm_scan/native/* + main.zx）
├── lib/                   # 工具共享库（zynx_syntax CST/parser、zynx_binfmt 格式读取与校验器、zynx_compress 哈夫曼/RS-GF256、zynx_pkg 路径规范）
├── std/                   # 独立标准库（38 个 .zx 模块、11 个 .zm 清单，按 10 大类组织）
├── tools/                 # 配套工具源码（见「CLI 与配套工具」）
├── benchmarks/            # 性能基准（matmul_1024.zx、tcp_echo.zx、poll_echo.zx）
├── scripts/               # 构建/自举脚本、可选跨语言校验脚本 scripts/verify_binfmt.py 与 DDC 脚本
├── tests/                 # 示例程序与差分测试集
└── docs/                  # 教学文档、文法参考、ADR 与架构设计
```
*(归档的 Rust 种子编译器与差分基准位于独立仓库 [`Zynx-Seed`](https://github.com/Zynx-Projects/Seed.git)。)*

---

## 运行测试

```bash
# 三阶段自举 + 不动点校验 + 全套工具与格式验收
bash scripts/bootstrap_selfhosted.sh

# 单独运行测试套件（可加 --opt --binfmt-verify / --fixed-point）
./target/bootstrap-native/zxtest --zynxc ./target/bootstrap-native/zynxc --std-dir std --root .

# 检查工程标记（禁止裸 TODO/FIXME 与未知阶段标签）
./target/bootstrap-native/zxdoc --check-markers .

# 可选：对照归档种子做 DDC 验证（需另行检出 Zynx-Seed）
ZYNX_SEED_DIR=../Zynx-Seed bash scripts/ddc_check.sh
```

---

## 安装包

发布包默认包含 `zynxc` 与上述 6 个配套工具、`std/`、`bootstrap.lock`、`README*` 与双许可文件，并提供便携压缩包与 `stage0-zynxc-<target>`：

- **Windows x64（NSIS）**：`zynx-<VER>-windows-x64-setup.exe`（`packaging/windows/build_nsis.ps1`）
  - 默认以 `asInvoker` 启动，支持当前用户（`%LOCALAPPDATA%\Programs\Zynx`）与系统级（`C:\Program Files\Zynx`）安装，提供英/简界面并可选写入 `PATH` 与 `ZYNX_STD_DIR`。
  - 在已设置 `ZYNX_STD_DIR` 的机器上运行源码树便携版时，请显式传 `--std-dir std`。
- **macOS ARM64（`.pkg`）**：`zynx-<VER>-macos-arm64.pkg`（`packaging/macos/build_pkg.sh`）
  - 安装至 `/usr/local/lib/zynx`，wrapper 置于 `/usr/local/bin`；卸载执行 `sudo /usr/local/lib/zynx/uninstall.sh`。
  - 若未签名包被 Gatekeeper 拦截，可右键“打开”或先清除隔离属性：
    ```bash
    xattr -d com.apple.quarantine zynx-<VER>-macos-arm64.pkg
    # 或命令行安装：
    sudo installer -pkg zynx-<VER>-macos-arm64.pkg -target /
    ```
- **Linux x64 / ARM64（`.deb` / `.rpm`）**：`zynx_<PKG_VER>_<amd64|arm64>.deb`、`zynx-<PKG_VER>-1.<x86_64|aarch64>.rpm`（`packaging/linux/build_deb.sh`、`packaging/linux/build_rpm.sh`）
  - 安装至 `/usr/lib/zynx`，wrapper 置于 `/usr/bin`（保留未 `strip` 的静态 ELF64 二进制）。
  - 若 `PATH` 同时包含便携目录，排在前面的路径优先。

---

## 许可证

`SPDX-License-Identifier: MIT OR Apache-2.0`

Copyright (c) 2026 Zynx-Projects, CreationWong, and contributors

本项目（含 `bootstrap/seed-compat/v0/`；独立归档仓库 `Zynx-Seed` 另附同一套双许可文件）采用 [MIT](LICENSE-MIT) 或 [Apache-2.0](LICENSE-APACHE) 双许可，你可任选其一（详见 [LICENSE](LICENSE)）。品牌与商标政策见 [TRADEMARK.md](TRADEMARK.md)。

**编译产物说明**：用 `zynxc` 编译出的程序（包括其中包含的标准库代码）不受本许可约束，可按任意条款分发，无需署名。
