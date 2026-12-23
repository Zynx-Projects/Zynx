# Zynx

[中文](README.md) | [English](README.en.md)

**Zynx**（`/zɪŋks/`）是一门面向底层系统开发、独立原生工具链与可复现自举构建的静态编译型编程语言。

Zynx 拥有**纯手写、零外部工具链的原生编译器（支持 x86-64 与 Apple Silicon ARM64）**，能够**直接生成可运行的 Windows PE32+（`.exe`）、Linux 静态 ELF64 与 macOS ARM64 Mach-O（内置纯手写 SHA-256 ad-hoc 代码签名）可执行文件**——无需 C 编译器、无需外部汇编器、无需外部链接器、无需 `codesign`，也不依赖额外运行时或第三方库；同时已完成**从 Rust 种子编译器到纯 Zynx 自举编译器的完整可复现三阶段 SHA-256 不动点验证**。

- **文件后缀规范**：`.zx`（源码文件） · `.zm`（项目/模块清单 `zynx.zm` / `mod.zm` / `std.zm`） · `.zp`（Zynx 原生预编译包）
- **编译器命令**：`zynxc`（纯 Zynx 自举原生编译器） · `zxtest` / `zxfmt` / `zxdoc` / `zxdb` / `zxprof` / `zxpkg`（纯 Zynx 自举工具链）

---

## 核心特性

- **零外部工具链原生编译**：默认直接输出原生 x86-64 / ARM64 机器码与确定性 PE32+ / 静态 ELF64 / Mach-O 二进制（Windows 仅调用内核 `kernel32.dll` 并原生支持全链路 UTF-8 控制台/路径/参数；Linux 直接触发 `syscall`；macOS ARM64 直接生成 16 KiB 页对齐 Mach-O + `LC_DYLD_CHAINED_FIXUPS` + 内置 SHA-256 ad-hoc `LC_CODE_SIGNATURE`，仅绑定 `/usr/lib/libSystem.B.dylib`）。
- **极简核心 + 外置可校验标准库**：关键字（43 个）全部已在 `v0.1.0` 实现，控制台格式化（含 `printf`）、泛型容器（`Option<T>`、`Result<T, E>`、`Vec<T>`）、文件系统与进程助手全部实现于外置纯 Zynx 标准库（`std/`），按 `--std-dir` > `ZYNX_STD_DIR` > `zynx.zm` > `<exe_dir>/std`（含最多 4 级父目录） > `./std` 确定性加载（已移除源码祖先目录搜索；规范见 [module-loader.md](docs/module-loader.md)）。自举与 CI 脚本会对照 `bootstrap/bootstrap.lock` 中的 `std_hash` 校验仓库 `std/` 完整性，而用户显式 `--std-dir` / `ZYNX_STD_DIR` 覆盖则由调用方自行负责。
- **现代系统语言语法（v0.5.0）**：支持编译期单态化泛型函数与泛型 `struct<T>` / `enum<T>` / `class<T>`、`try` 错误传播与 `Result<T, E>`（沿正常退出与 `try` 传播按 LIFO 执行 `defer` 与 RAII 析构；运行时陷阱 `101` 与 `panic` `1` **不做栈展开**，不执行 `defer`/析构）、默认开启的切片/字符串越界与除零/溢出运行时安全检查（`--unchecked` 可关闭；裸指针 `*T` 下标与悬垂访问遵循 C 语义、**不检查**）、`--strict` 严格模式禁止隐式变量声明（`E0243`）、`class`/`interface`、捕获闭包 `Fn`、变长参数 `...T`、`any` 动态箱、带载荷 `enum` 与穷尽 `match`、切片 `[]T`、元组多返回值及词法作用域 LIFO `defer`。
- **底层精确控制与人体工学增强（Phase A–G）**：内建定宽数值类型（`i8`/`i16`/`i32`/`u16`/`u32`/`u64`/`f32`，及别名 `i64`/`f64`）、`@repr(C)` 结构体布局、`@error("EUXXX", "msg");` 编译期用户诊断、默认参数与命名参数（`name: value`）、`this` 接收者扩展函数、元组解构声明 `val (a, b) = ...;`、非空/解包后缀 `!!`（`Option<T>` / `*T` / `[]T`）、保守 `may-be-freed` `delete` 静态检查（`E0244` 重复释放 / `E0245` 释放后使用，跨 `if`/`else`/`match` 分支合并；不含别名追踪）、逃逸 `this` 捕获告警（`W0202`）、`std/ffi` 动态库加载与 C ABI 跳板，以及基于 `std/ffi` 的 `std/net`（三端 TCP/UDP）。同时保持 C 式编写自由与渐进式 `camelCase` 风格规范（见 [style.md](docs/style.md) 与 [comments.md](docs/comments.md)）。
- **模块化纯 Zynx 自举与 DDC 信任链**：纯 Zynx 自举编译器源码按管线拆分为 [`compiler_zx/`](compiler_zx/zynx.zm)（`core`、`diag`、`lexer`、`ast`、`parser`、`sema`、`module`、`native/*`、`main.zx`），日常开发与 CI 直接从已锁定的 `bootstrap/stage0/` 信任锚执行无 Rust、零 `cc` 三阶段不动点（`sha256(stage2) == sha256(stage3)`），并提供 `scripts/ddc_check.sh` 对照归档仓库 [`Zynx-Seed`](https://github.com/Zynx-Projects/Seed.git) 进行 Diverse Double-Compilation 验证。

---

## 语言速览

```zynx
import "std/console";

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
> 若输入 `World`，输出为：`Hello, Zynx World! score = 84`。

---

## 快速开始

### 环境要求

- **无 Rust 日常构建**：直接从固定信任锚 `bootstrap/stage0/`（哈希锁定于 `bootstrap/bootstrap.lock`）运行三阶段自举，无需安装 Rust 或 C 编译器。
- **可选种子对照**：仅在做 DDC 对照或维护归档种子时需要 Rust stable（零第三方 crate）；需另行检出 [`Zynx-Seed`](https://github.com/Zynx-Projects/Seed.git)。主仓库不是 Cargo workspace。
- **支持的主机**：Windows x64、Linux x64、macOS Apple Silicon（ARM64）。其他主机不会静默回退，必须显式传 `--target` 交叉编译；`run` 只执行本机目标。

> `bootstrap/stage0/` 下的二进制被 `.gitignore` 忽略，不随仓库提交。首次构建请从 Release 产物取得 `stage0-zynxc-<target>`，放到 `bootstrap/stage0/zynxc-<target>`（Windows 加 `.exe`），或用 `--stage0 <path>` / `ZYNX_STAGE0=<path>` 指定；脚本会按 `bootstrap/bootstrap.lock` 校验其 SHA-256。

### 1. 构建并复现纯 Zynx 原生编译器（`zynxc`）

只需一条脚本，无需任何 C 编译器（脚本会自动清空 `PATH`），默认使用已校验的 `stage0` 执行完整三阶段自举 `stage0 → zynxc_1 → zynxc_2 == zynxc_3`：

```powershell
# Windows（默认无 Rust 自举）
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/bootstrap_selfhosted.ps1

# Linux / macOS（默认无 Rust 自举）
bash scripts/bootstrap_selfhosted.sh
```

（`scripts/bootstrap_native.{sh,ps1}` 是转发包装，默认走同一套 `stage0` 自举流程。）

完成后，通过 SHA-256 不动点验证的**纯 Zynx 自举原生编译器**位于：
- Windows：`target/bootstrap-native/zynxc.exe`
- Linux：`target/bootstrap-native/zynxc`
- macOS：`target/bootstrap-native/zynxc`

只有全部行为与差分检查通过后，脚本才会发布 canonical 产物；中途失败不会覆盖上一版。

### 2. 编译并运行示例

```powershell
# 零 C 编译器直接编译并运行 Hello World
.\target\bootstrap-native\zynxc.exe run tests/hello.zx

# 运行交互式控制台示例（支持输入姓名、行与字节）
.\target\bootstrap-native\zynxc.exe run tests/console_demo.zx
```

### 3. 交叉编译 Windows 与 Linux 原生可执行文件

```powershell
# 输出 Windows x86-64 PE32+ (.exe)
.\target\bootstrap-native\zynxc.exe build --target windows-x64 tests/hello.zx -o hello_win.exe

# 输出 Linux x86-64 静态 ELF64 可执行文件
.\target\bootstrap-native\zynxc.exe build --target linux-x64 tests/hello.zx -o hello_linux

# 输出 macOS Apple Silicon ARM64 Mach-O 可执行文件（自签名）
./target/bootstrap-native/zynxc build --target macos-arm64 tests/hello.zx -o hello_macos
```

---

## 标准库模块

所有标准模块均以纯 Zynx 源码存放在独立 `std/` 目录中，通过 `import "std/<名称>";` 按需导入，可在不重编编译器的前提下独立更新。查找路径、`.zm` 清单与 `std_hash` 校验边界只以 [module-loader.md](docs/module-loader.md) 为准：

| 模块 | 导入写法 | 主要能力 |
| --- | --- | --- |
| **控制台 I/O**（可选） | `import "std/console";` | `printf`（默认推荐：`printf(x)` / `printf("{x}")` / `printf("{}", x...)`）、`println`、`eprintln`、`print`、`eprint`、`input`、`read_line`、`read_byte` |
| **基础文件与目录** | `import "std/fs";` / `import "std/dir";` | `read_file`、`try_read_file`、`write_file`、`append_file`、`file_exists`、`file_size`、`mkdir_all`、`read_dir`、`remove_dir_all`、`getcwd`、`chdir` |
| **底层内存、区域分配与路径** | `import "std/mem";` / `import "std/arena";` / `import "std/rc";` / `import "std/path";` | `alloc`/`realloc_bytes`/`copy_bytes`/`free`/`str_free` 及 L2 泛型封装（`allocArray<T>`、`allocZeroed<T>`、`allocBytesAligned`、`sliceFromParts<T>`）、RAII `Arena`、库级 `Rc<T>`/`Arc<T>`、`path_join`/`path_basename`/`path_dirname`/`path_ext` |
| **系统、进程与时间** | `import "std/os";` / `import "std/process";` / `import "std/time";` | `os_id`、`arch_id`、`arg_count`、`arg_get`、`env_get`、`panicCode`、`run_cmd`、`run_capture`、`ProcessOutput`/`runProcessInto`、`clock_monotonic_ns`/`monotonicNs`/`wallClockUnixSec`/`wallClockNs`/`unixToUtcDateTime`/`formatRfc3339*` |
| **并发与异步** | `import "std/sync";` / `import "std/thread";` / `import "std/async";` | `AtomicInt`、`Mutex`、RAII `Lock`、`WaitGroup`、`spawn_thread`/`join_thread`、`IntChannel`、协作式 `Executor` |
| **高层抽象、容器与数学** | `import "std/option";` / `import "std/result";` / `import "std/vec";` / `import "std/string";` / `import "std/collections";` / `import "std/math";` / `import "std/scope";` | 泛型 `Option<T>`、`Result<T, E>`、RAII `Vec<T>`（含 `asSlice`）/`String`/`StringBuilder`/`Deque<T>`/`RingBuf<T>`/`BitSet`/`HashMap<K, V>`、字符串工具（`indexOf`/`strDup`/`split`/`join`/`replace`/`parseInt`/`parseFloat`/`formatFloat`）、基础 IEEE-754 数学（`sin`/`cos`/`tan`/`atan`/`atan2`/`exp`/`log`/`log2`/`pow`/`floor`/`ceil`/`round`/`fmod`/`isnan`/`isinf`）、作用域函数 `let`/`also`/`run`（旧 `Complex`/`Matrix`/`OptionInt`/`ResultInt`/`ResultStr`/`IntList`/`StrIntMap` 标记 deprecated） |
| **FFI 与基础网络** | `import "std/ffi";` / `import "std/net";` | `dl_open`/`dl_sym`/`dl_close`/`ffi_call6`、基础 C/S + TCP/UDP（`TcpListener`/`TcpStream`/`UdpSocket` 含 `recvFrom`/`tcpConnectTimeout`/超时/非阻塞/`pollFds`/`pollOne`/`parseIpv4`）与二层原语（`MacAddr`/`EthHeader`/`parseMac`/`encodeEthHeader`/`decodeEthHeader`/`ifaceIndex`/`ifaceMacAddr`/`L2Socket`）；不做 DNS/HTTP 扩张（旧 `parseHttpRequestLine` 标记 deprecated） |
| **熵源、随机与密码学** | `import "std/entropy";` / `import "std/rand";` / `import "std/crypto";` | 跨平台 OS 硬件熵源 `std/entropy`、已解耦的通用 PRNG `std/rand`（`SplitMix64`、`Xoshiro256**`、`deviceRandom*`）；`std/crypto`（Tier 1 未审计）已于 v0.6 冻结标记 deprecated，计划 v0.7 迁出为 `zx-crypto`（详见 [stdlib.md](docs/stdlib.md)） |
| **JSON 与性能/调试** | `import "std/json";` / `import "std/prof";` / `import "std/dbg";` | 纯 Zynx JSON 解析/序列化、`ZPROF1` 追踪记录器、独立调试支持原语（仅 `zxdb` 使用） |
| **I/O 聚合门面** | `import "std/io";` | 同时导入 `std/console` 与 `std/fs`，并提供 `readTextInto`/`writeText`/`appendText`（`Result<int, IoError>`） |

错误语义、字符串所有权、平台差异和已知限制见 [标准库契约](docs/stdlib.md)。

用户多文件模块支持 `.zx` 与目录模块 `mod.zm`（如 `import "./utils";` 可解析 `utils.zx` 或 `utils/mod.zm`），也可在 `zynx.zm` 中通过 `dep <别名> "<目录>";` 声明本地依赖。

---

## CLI 参考

```text
zynxc build [--std-dir <dir>] [--target windows-x64|linux-x64|macos-arm64] [-g|--debug] [--timings] [--profile <trace>] [--strict] [--unchecked] [--emit=obj|--lib=static|--lib=dynamic|--lib=zp] [--emit-header <path.h>] [-L <dir>] [-l <lib>] <file.zx|file.zm> [-o <out>]
zynxc run   [--std-dir <dir>] [--target windows-x64|linux-x64|macos-arm64] [-g|--debug] [--timings] [-L <dir>] [-l <lib>] <file.zx|file.zm>
zynxc lex   <file.zx>
zynxc parse <file.zx>
zynxc --help | --version

# 纯 Zynx 独立工具链（由 zynxc 自举构建）
zxtest  --zynxc <bin> --std-dir <dir> --root <dir>     # 运行测试套件（含 std/ /// doctest）
zxfmt   [--write|--check|--verify] <file.zx>           # 无损 CST 源码格式化（含注释排版规则）
zxdoc   [--check|--deny-missing|--check-markers] <path> [-o <dir>] # API 文档提取与注释/标记检查
zxdb    inspect|symbols|addr2line|run|dap ...          # DWARF v4 调试器与 DAP 服务端
zxprof  chrome|flamegraph|summary <trace.zprof>        # Chrome Trace / FlameGraph 分析器
zxpkg   init|build|pack|verify ...                     # 包管理器与增量构建缓存
```

> 注：所有命令行输入文件必须显式带有 `.zx` 或 `.zm` 后缀；不带后缀的词元一律当作命令名，不存在该命令时报错（退出码 `2`）。`run` 只允许本机目标，跨目标请使用 `build`；`run` 当前不转发用户程序参数，需要 `argv` 时请先 `build` 再直接运行产物。

| 退出码 | 含义 |
| --- | --- |
| `0` | 成功 |
| `1` | 词法、语法、模块加载、语义或代码生成诊断错误 |
| `2` | 命令行参数用法错误，或主机/目标组合不受支持 |
| `3` | 输入文件读取或输出文件写入失败 |

---

## 文档导航

| 文档 | 说明 |
| --- | --- |
| [形式文法参考](docs/grammar.md) | 43 个关键字、运算符优先级与完整 EBNF 文法 |
| [编译器架构与设计](docs/design.md) | 前端管线、原生 x86-64/ARM64、PE32+ / ELF64 / Mach-O、错误码与确定性设计 |
| [标准库契约](docs/stdlib.md) | 错误/所有权/平台能力矩阵与已知限制 |
| [模块加载器规范](docs/module-loader.md) | `std/` 查找顺序、`.zm` 清单、`std_hash` 信任边界（SSOT） |
| [运行时安全语义](docs/runtime-semantics.md) | 越界/除零/溢出陷阱、`--unchecked` 与 panic 行为 |
| [命名与代码风格规范](docs/style.md) | 命名约定、L0–L2 原语封装分层与 C 式编写自由红线 |
| [注释规范与 `zxdoc`](docs/comments.md) | `//!`/`///` 结构化文档注释、工程标记、`zxfmt`/`zxdoc`/`zxtest` 协作 |
| [ABI / 对象模型 / 泛型 ADR](docs/adr-abi-v1.md) | [ABI v1](docs/adr-abi-v1.md) · [对象模型](docs/adr-object-model.md) · [泛型类型](docs/adr-generic-types.md) |
| [性能基线](docs/performance.md) | 可复现的历史测量、结果解读与优化决策 |

---

## 目录结构

```text
.
├── bootstrap/             # 信任锚 stage0 锁定清单（bootstrap.lock）与再生说明
├── compiler_zx/           # 模块化纯 Zynx 原生编译器源码（zynx.zm + core/diag/lexer/ast/parser/sema/module/native/* + main.zx）
├── lib/                   # 工具共享基础库（zynx_syntax CST/parser、zynx_binfmt ELF/PE/Mach-O/DWARF 读取器）
├── std/                   # 独立纯 Zynx 标准库（含 arena/rc/math/scope/ffi/net 等 26 个模块 + std.zm）
├── tools/                 # 纯 Zynx 独立工具（zxtest、zxfmt、zxdoc、zxdb、zxprof、zxpkg）
├── benchmarks/            # 工作负载基准（matmul_1024.zx、tcp_echo.zx）
├── scripts/               # 自举脚本（bootstrap_selfhosted.{sh,ps1}）、DDC 与归档脚本
├── tests/                 # 示例程序（hello.zx、console_demo.zx 等）与差分测试集
└── docs/                  # 双语教学文档、文法参考、ABI/对象模型 ADR 与架构设计
```
*(Rust 种子编译器归档与差分基准已独立移至 [`Zynx-Seed`](https://github.com/Zynx-Projects/Seed.git)。)*

---

## 运行测试

```bash
# 无 Rust 三阶段自举 + 不动点校验 + 全量 zxtest/zxfmt/zxdoc/zxdb/zxprof/zxpkg 验收
bash scripts/bootstrap_selfhosted.sh

# 单独运行纯 Zynx 测试套件（加 --fixed-point 可重复校验三阶段不动点）
./target/bootstrap-native/zxtest --zynxc ./target/bootstrap-native/zynxc --std-dir std --root .

# 检查工程标记（每次传入一个文件或目录；禁止裸 TODO/FIXME 与未知阶段标签）
./target/bootstrap-native/zxdoc --check-markers .

# 可选：与归档 Rust 种子做 DDC 对照（需要另行检出 Zynx-Seed）
ZYNX_SEED_DIR=../Zynx-Seed bash scripts/ddc_check.sh
```

---

## 安装包

发布包默认包含 6 个核心工具（`zynxc`、`zxtest`、`zxfmt`、`zxdoc`、`zxdb`、`zxprof`）、`std/`、`bootstrap.lock`、`README*` 与双许可文件，并保留便携压缩包及 `stage0-zynxc-<target>`（目前尚无官方包服务器，`zxpkg` 默认不随安装包分发到用户电脑，仍保留在源码树中构建并参与 CI 测试，可用于本地 `ZYNXLOCK2` 与 `.zp` 校验）：

- **Windows x64（NSIS）**：`zynx-<VER>-windows-x64-setup.exe`（构建脚本：`packaging/windows/build_nsis.ps1`）
  - 默认以 `asInvoker`（无 UAC）启动，支持当前用户（`%LOCALAPPDATA%\Programs\Zynx`）与系统级（`C:\Program Files\Zynx`，自动提权重启）双模式及英/简双语界面；默认勾选安全写入 `PATH` 与 `ZYNX_STD_DIR`（兼容 `cmd.exe` 裸命令）。
  - 源码树便携开发版在已设置 `ZYNX_STD_DIR` 的机器上请显式传 `--std-dir std`。
- **macOS ARM64（`.pkg`）**：`zynx-<VER>-macos-arm64.pkg`（构建脚本：`packaging/macos/build_pkg.sh`）
  - 安装至 `/usr/local/lib/zynx` 并在 `/usr/local/bin` 放置 wrapper；卸载执行 `sudo /usr/local/lib/zynx/uninstall.sh`。
  - 未签名包若被 Gatekeeper 拦截，可右键点击“打开”，或先解除隔离再安装：
    ```bash
    xattr -d com.apple.quarantine zynx-<VER>-macos-arm64.pkg
    # 或命令行安装：
    sudo installer -pkg zynx-<VER>-macos-arm64.pkg -target /
    ```
- **Linux x64（`.deb` / `.rpm`）**：`zynx_<PKG_VER>_amd64.deb`、`zynx-<PKG_VER>-1.x86_64.rpm`（构建脚本：`packaging/linux/build_deb.sh`、`packaging/linux/build_rpm.sh`）
  - 安装至 `/usr/lib/zynx` 并在 `/usr/bin` 放置 wrapper（严禁 `strip`，完整保留静态 ELF64 二进制）。
  - 若 `PATH` 中同时存在自行解压的便携版目录，排在前面的路径优先级更高。

---

## 许可证

`SPDX-License-Identifier: MIT OR Apache-2.0`

Copyright (c) 2026 Zynx-Projects, CreationWong, and contributors

本项目（含 `bootstrap/seed-compat/v0/`；独立归档仓库 `Zynx-Seed` 另附同一套双许可文件）采用 [MIT](LICENSE-MIT) 或 [Apache-2.0](LICENSE-APACHE) 双许可，你可任选其一（详见 [LICENSE](LICENSE)）。品牌与商标使用政策见 [TRADEMARK.md](TRADEMARK.md)。

**编译产物说明**：用 zynxc 编译出的程序（包括其中包含的标准库代码）不受本许可约束，可按任意条款分发，无需署名。
