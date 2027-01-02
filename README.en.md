# Zynx

[中文](README.md) | [English](README.en.md)

**Zynx** (`/zɪŋks/`) is a statically compiled systems programming language without a garbage collector. It targets developers who want **direct memory and layout control, fast standalone native binaries, and no heavy cross-platform toolchain to maintain**—CLI tools, system daemons, low-level libraries, and socket primitives.

- **File extensions**: `.zx` (source) · `.zm` (manifests `zynx.zm` / `mod.zm` / `std.zm`) · `.zp` (offline library package)
- **Current version**: `v0.7.2` (centered on `zynxc`; see [CLI & Companion Tools](#cli--companion-tools))

---

## What Problem It Solves

Building native tools typically forces a trade-off among three pain points:

1. **Cross-platform toolchain weight**: Shipping a small utility in C/C++/Rust for Windows, Linux, and macOS usually means gigabytes of SDKs, LLVM, MSVC/MinGW, Xcode CLT, and cross-compilation sysroots.
2. **Low-level control vs. sane defaults**: C is small and direct, yet lacks generics, algebraic error types, scoped cleanup, default bounds checks, and a module system. Go streamlines packaging and cross-compilation, yet embeds a GC and limits raw memory/ABI layout control.
3. **Ceremony and compile time**: Rust delivers strong memory safety guarantees, at the cost of borrow-checker overhead and slower compilation when you only need a pragmatic system tool or prototype.

Zynx aims at a narrower middle ground:

| Aspect | C | Rust | Go | Zynx |
| --- | --- | --- | --- | --- |
| Memory & layout | Manual, no GC | Manual / ownership, no GC | GC | Manual (raw `*T`, `@repr(C)`, `alloc`/`free`/`delete`), no GC |
| Default safety checks | None | Borrow checker + runtime checks | Runtime checks | Checked `[]T`/`str` bounds & div/mod-zero/`INT_MIN / -1` traps by default (`--unchecked` opts out); raw `*T` follows C semantics (unchecked) |
| Abstraction & errors | Macros / status codes | Generics / `Result` / `?` | Generics / multi-return | Monomorphized generics, `Option`/`Result`/`try`, `defer`/RAII, `class`/`interface`, closures `Fn` |
| Cross-compilation deps | Cross-compiler + sysroot | Target toolchain + linker | Built-in (without CGO) | Single `zynxc` binary emits Win64 / Linux x64 / Linux ARM64 / macOS ARM64 with no external `cc`/`as`/`ld`/`codesign` |
| Runtime model | libc / CRT | libc / CRT | Embedded GC runtime | No GC; executables bind directly to base OS interfaces |
| Sweet spot | Existing C ecosystem | High-assurance complex systems | Networked services | Lightweight cross-platform CLI/system tools, low-level libs, reproducible builds |

> **Scope & limits**: Zynx is **not** a memory-safety replacement for Rust (there is no borrow checker; dangling or out-of-bounds raw `*T` accesses are unchecked, and static `delete` checks are conservative `may-be-freed` without alias tracking), nor an all-in-one web ecosystem (`std/` deliberately omits HTTP/DNS/TLS clients).

---

## Key Design Decisions

- **Single-binary 4-target cross-compilation & reproducible builds**: One `zynxc` binary (~4 MB; see [docs/performance.md](docs/performance.md) for measured sizes) emits x86-64 and ARM64 machine code using register-passing **Internal ABI v2** across all four targets (see [docs/adr-abi-v2.md](docs/adr-abi-v2.md)). ELF64 and Mach-O outputs remain deterministic by default; PE32+/COFF `TimeDateStamp` defaults to the current Unix wall-clock timestamp and zeroes out with `--reproducible` for byte-identical builds. Optimization levels `-O0` (default, off), `-O1`, `-O`/`-O2` (including `os_id()`/`arch_id()` target-check folding and dead-branch pruning, executable-only pruning of unreferenced `@export("c")` functions, all-zero PE `.data` emitted as BSS, and x64 `.rodata` GC), and `-O3` are supported (`-g` downgrades to `-O0`).
- **Direct OS interfaces with explicit platform boundaries**:
  - **Windows x64 (PE32+)**: Default executables **statically import only `kernel32.dll`** (no MSVC/MinGW CRT) with `DYNAMIC_BASE | HIGH_ENTROPY_VA` ASLR (`.reloc` section), emitting all-zero `.data` as BSS (zero bytes on disk). UTF-8 console and path I/O work by calling `SetConsoleCP(65001)` / `SetConsoleOutputCP(65001)` and converting via `MultiByteToWideChar` / `WideCharToMultiByte` for `*W` APIs (legacy consoles still depend on font/codepage support). Extensions such as `ws2_32.dll` are loaded on demand at runtime via `std/sys/ffi` (`LoadLibraryW`).
  - **Linux x64 (static ELF64)**: Ships with **no libc and no `ld-linux`**, includes non-executable `PT_GNU_STACK`, and issues x86-64 Linux `syscall`s directly. Consequently, `std/net/net` on Linux uses direct `syscall`s (`AF_INET` TCP/UDP and `AF_PACKET` L2) and **does not use `dl_open`**, whereas `std/sys/ffi`'s `dl_open`/`dl_sym` **cannot load shared libraries** in static ELF64 executables (they return `null` and populate `dl_error()`; `ffi_call6` works on in-process function pointers only). Raw `syscall`s target the standard Linux x86-64 ABI directly without a glibc/musl layer, so strict seccomp profiles or non-standard ABIs must permit the syscalls used.
  - **Linux ARM64 (static ELF64)**: Emits `EM_AARCH64` static ELF64 binaries with default `64 KiB` page alignment (configurable via `--page-size 4096|16384|65536`) and non-executable `PT_GNU_STACK`, with **no libc and no `ld-linux`**, using direct `linux_syscall6` (`asm-generic` syscall numbers) and `vDSO DT_GNU_HASH`. As on Linux x64, `std/net/net` uses direct `syscall`s while `std/sys/ffi`'s `dl_open`/`dl_sym` cannot load shared libraries.
  - **macOS ARM64 (Mach-O)**: Emits 16 KiB-aligned Mach-O binaries (`LC_DYLD_CHAINED_FIXUPS` and built-in SHA-256 ad-hoc `LC_CODE_SIGNATURE`) linking only `/usr/lib/libSystem.B.dylib`; `std/net/net` resolves `libSystem` symbols through `std/sys/ffi` (`dlopen`/`dlsym`).
  - **WebAssembly (`wasm32-browser` / `wasm32-wasi`)**: Emits zero-dependency `.wasm` modules and self-hosted `zynxc.wasm` (verified `gen2 == gen3` fixed point, with `TypeInfo`/`EX_IS`, vtables, exit-`101` safety traps, and `Result` `main`), paired with `web/` (`zynx-host.mjs`, `zynx-run.mjs`, and Web Worker `playground/` with module cache, Stop/Timeout, `#code=` sharing, and `?embed=1` mode).
  - **Pure 32-bit native targets**: Adds `windows-x86` (PE32 `0x014C`, live-verified on WOW64 with `gen1 == gen2 == gen3` fixed point, all 7 tools built, 49 runtime tests, native `@asm("x86")` execution, and `zxdb run` breakpoint debugging), `linux-x86` (static ELF32 `EM_386`, live-verified on Debian 13 `x86_64` `CONFIG_IA32_EMULATION=y` with `clone`/`futex` threads, fixed-point bootstrap, and `zxtest --opt --binfmt-verify` 214/0), `linux-arm` (static ELF32 `EM_ARM` EABI5 hard-float, expanded with `clone`/`futex` threads, `run_capture`, `ffi`/`dl`, OOP RTTI, `Result` `main`, `try`/`defer`, and 64-bit float casts), and `windows-arm` (Thumb-2 PE32 `0x01C4` with `IMAGE_REL_BASED_THUMB_MOV32` relocations and Thumb LSB=1 entry); `@asm("x86")` and `@asm("arm")` (A32/T32) are implemented, with `linux-x86`/`linux-arm`/`windows-arm` runtime upgrades and `@asm` cross-builds structurally verified (headers, relocations, and DWARF) pending native host or QEMU/CI execution. The 32-bit `stage0` anchor baseline targets `v0.7.0` (see `bootstrap/README.md`).
- **Inspectable, independently updatable `std/`**: Console formatting, generic containers, filesystem/process helpers, concurrency, networking, regex, charset transcoding, and localization live in `std/` as Zynx source so they can be audited or updated without rebuilding the compiler. Search order, `.zm` manifests, implicit prelude, and the `std_hash` trust boundary are defined solely in [docs/module-loader.md](docs/module-loader.md).
- **C-level directness with modern systems ergonomics**:
  - 43 keywords cover fixed-width numbers (`i8`/`i16`/`i32`/`u16`/`u32`/`u64`/`f32`, aliases `i64`/`f64`), `@repr(C)`, raw `*T`, slices `[]T`, tagged `enum`s with exhaustive `match`, tuple multi-returns and destructuring `val (a, b) = ...;`, monomorphized generics, `class`/`interface`, capturing closures `Fn`, variadic `...T`, boxed `any`, default/named arguments, `this`-receiver extensions, postfix `!!` unwrap, multiline raw strings (`r"..."`/`r#"..."#`) and `\uXXXX`/`\u{H...}` Unicode escapes, Rust/C dual `import` syntax with `mod.zm` directory re-exports (backed by a 3-stage non-recursive import planner with conservative umbrella pruning enabled by default; opt out via `--no-import-opt` or inspect with `--import-plan`), contextual `async fn`/`.await`, unrestricted MSVC-style inline assembly blocks `@asm("x64"|"arm64"|"x86"|"arm") { ... }`, and `@error("EUXXX", "msg");`.
  - Normal returns and `try` propagation run LIFO `defer` and RAII destructors; runtime traps (exit **101**) and `panic` (exit **1**) do **not** unwind the stack.
  - `--strict` forbids implicit variable declarations (`E0243`); static safety analysis flags obvious double deletes (`E0244`), use-after-delete (`E0245`), use-after-move (`E0252`, with runtime drop flags), returning local stack addresses (`E0253`), and escaping bare `this` captures (`E0254`).
  - Offline packages use the 8-section `ZPX1` format (`ZXB1` precompiled optimized AST, `ZXI1` interface table, non-critical `ZXD1` dependency TLV, `ZHF1` compression, `ZXC1` triple SHA-256 with 1%–10% `RS-GF256` recovery records, and `ZPE1` footer) with project/user/global scopes, SemVer range completeness checks (`zxpkg deps`), and rollback on missing required dependencies.
  - Progressive `camelCase` conventions sit alongside C-style freedom (see [docs/style.md](docs/style.md) and [docs/comments.md](docs/comments.md)).
- **Reproducible builds**: Routine builds run a 3-stage fixed-point bootstrap from the pinned `bootstrap/stage0/` anchor without Rust or a C compiler; optional Diverse Double-Compilation checks against the archived Rust seed in [`Zynx-Seed`](https://github.com/Zynx-Projects/Seed.git) are available via `scripts/ddc_check.sh`.

---

## Quick Taste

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
> With input `World`, this prints: `Hello, Zynx World! score = 84`.

---

## Quick Start

### Prerequisites

- **Supported hosts**: Windows x64, Linux x64, macOS Apple Silicon (ARM64). Other hosts fail explicitly unless `--target` is passed; `run` executes host-target binaries only.
- **Build requirements**: No Rust or C compiler required. Binaries under `bootstrap/stage0/` are gitignored and not committed—download `stage0-zynxc-<target>` from a Release and place it at `bootstrap/stage0/zynxc-<target>` (`.exe` on Windows), or pass `--stage0 <path>` / `ZYNX_STAGE0=<path>`. The script verifies its SHA-256 against `bootstrap/bootstrap.lock`.
- **Optional seed check**: Rust stable and a separate [`Zynx-Seed`](https://github.com/Zynx-Projects/Seed.git) checkout are only needed for `scripts/ddc_check.sh` or maintaining the archived seed.

### 1. Build from Source

```powershell
# Windows
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/bootstrap_selfhosted.ps1

# Linux / macOS
bash scripts/bootstrap_selfhosted.sh
```

The script verifies `stage0 → zynxc_1 → zynxc_2 == zynxc_3` and runs the acceptance suite before publishing to `target/bootstrap-native/zynxc` (`zynxc.exe` on Windows). A failed run leaves the previous binary intact. `scripts/bootstrap_native.{sh,ps1}` forward to the same workflow.

### 2. Run & Cross-Compile

```powershell
# Build and run host examples
.\target\bootstrap-native\zynxc.exe run tests/hello.zx
.\target\bootstrap-native\zynxc.exe run tests/console_demo.zx

# Cross-compile to all four targets from any supported host (pass -O to enable optimizations; off by default)
.\target\bootstrap-native\zynxc.exe build --target windows-x64 tests/hello.zx -o hello_win.exe
.\target\bootstrap-native\zynxc.exe build --target linux-x64 tests/hello.zx -o hello_linux
./target/bootstrap-native/zynxc build --target linux-arm64 tests/hello.zx -o hello_linux_arm64
./target/bootstrap-native/zynxc build --target macos-arm64 tests/hello.zx -o hello_macos
```

---

## Standard Library Modules

Standard modules live in `std/` as Zynx source—38 `.zx` modules and 11 `.zm` manifests (`std.zm` plus 10 category `mod.zm` files)—loaded via `import "std/<category>/<name>";`, Rust-style path groups, or directory `mod.zm` re-exports (legacy flat paths remain supported and emit deprecation warning `W0108` for non-`std/` user code only; `std/` internals are exempt). An implicit `std/core/{mem,option,result}` prelude is loaded by default (user definitions silently shadow it; opt out with `--no-prelude` or `ZYNX_NO_PRELUDE=1`). See [docs/stdlib.md](docs/stdlib.md) for error/ownership semantics and platform matrices, and [docs/module-loader.md](docs/module-loader.md) for search order, 3-stage import optimization, and the `std_hash` trust boundary.

```text
import std::{math as m, sys::os, text::string, time};
import "std/core";
import "std/core" as { mem as cm, result };
```

| Module | Import | Provided APIs |
| --- | --- | --- |
| **Console I/O** | `import "std/io/console";` | `printf` (recommended), `println`, `eprintln`, `print`, `eprint`, `input`, `read_line`, `read_byte` |
| **Files & Directories** | `import "std/io/fs";` / `import "std/io/dir";` | `read_file`, `try_read_file`, `write_file`, `append_file`, `file_exists`, `file_size`, `mkdir_all`, `read_dir`, `remove_dir_all`, `getcwd`, `chdir` |
| **Memory, Arenas & Paths** | `import "std/core/mem";` / `import "std/core/arena";` / `import "std/core/rc";` / `import "std/io/path";` | `alloc`/`realloc_bytes`/`copy_bytes`/`free`/`str_free`, generic helpers (`allocArray<T>`, `allocZeroed<T>`, `allocBytesAligned`, `sliceFromParts<T>`, `swapRaw<T>`), RAII `Arena`, library `Rc<T>`/`Arc<T>`, `path_*` |
| **OS, Environment, Process & Time** | `import "std/sys/os";` / `import "std/sys/sys";` / `import "std/sys/process";` / `import "std/time/time";` / `import "std/time/tzdata";` | `os_id`, `arch_id`, `arg_count`, `arg_get`, `env_get`, `panicCode`; `setEnv`/`unsetEnv`/`listEnv`, `pid`/`ppid`/`cpuCount`/`pageSize`/`hostname`/`username`/`homeDir`/`tempDir`/`currentExePath`/`isTty`; `run_cmd`, `run_capture`, `ProcessOutput`/`runProcessInto`; `clock_monotonic_ns`/`monotonicNs`/`wallClock*`/`Duration`/`TimeZone`/TZif v1–v3/ISO tokens/`parseRfc3339` |
| **Concurrency & Async** | `import "std/sync/sync";` / `import "std/sync/thread";` / `import "std/sync/async";` | `AtomicInt`, `Mutex`, RAII `Lock`, `WaitGroup`, `spawn_thread`/`join_thread`, `Channel<T>`, `Reactor`, cooperative `Executor` |
| **Containers, Sorting, Math & Scope** | `import "std/core/option";` / `import "std/core/result";` / `import "std/collections/vec";` / `import "std/collections/collections";` / `import "std/collections/sort";` / `import "std/text/string";` / `import "std/math/math";` / `import "std/core/scope";` | Generic `Option<T>`, `Result<T, E>`, RAII `Vec<T>` (`asSlice`)/`String`/`StringBuilder`/`Deque<T>`/`RingBuf<T>`/`BitSet`/`HashMap<K, V>`, `sort<T>`/`sortBy`/`stableSortBy`/`binarySearchBy` (move-only RAII-safe), string helpers (`split`/`join`/`replace`/`parseInt`/`parseFloat`/`formatFloat`/`cmpStr`), IEEE-754 math (`sin`/`cos`/`tan`/`atan*`/`exp`/`log*`/`pow`/`floor`/`ceil`/`round`/`fmod`/`isnan`/`isinf`), scope helpers `let`/`also`/`run` |
| **Regex, Charset & i18n** | `import "std/text/regex";` / `import "std/text/charset";` / `import "std/text/charset_tables";` / `import "std/text/i18n";` / `import "std/text/i18n_data";` | Linear-time Thompson NFA / Pike VM regex (ReDoS-safe); UTF-8/16/32, ISO-8859-1/5/9/15, Windows-1251/1252, and GB18030 4-byte algorithmic transcoding; BCP 47 `Locale`, `MessageCatalog`, CLDR plurals, and 41 locale profiles |
| **FFI** | `import "std/sys/ffi";` | `dl_open`/`dl_sym`/`dl_close`/`dl_error`/`openLibResult`/`loadSymResult`/`ffi_call6`/`ffi_call_abi`/`ffi_call_abi_f64` (plus `ffiCallAbi*`/`ffiCallInts`). **Platform limits**: Windows uses `LoadLibraryW`, macOS uses `dlopen`; static ELF64 on Linux x64 / ARM64 has no dynamic loader, so `dl_open`/`dl_sym` return `null` with a `dl_error()` message, and `ffi_call6`/`ffi_call_abi*` accept in-process pointers only |
| **Basic Networking & Addressing** | `import "std/net/net";` / `import "std/sync/poll";` | C/S TCP/UDP (`TcpListener`/`TcpStream`/`UdpSocket`, `tcpConnectTimeout`, timeouts/non-blocking, `pollFds`/`pollOne`), IPv4/IPv6/`IpAddr`/CIDR/`SocketAddr`/MAC formatting & classification, and Layer-2 primitives (`MacAddr`/`EthHeader`/`ifaceIndex`/`ifaceMacAddr`/`L2Socket`). Windows loads `ws2_32.dll` dynamically (no raw L2 without Npcap/NDIS); Linux x64 / ARM64 call `syscall` directly (**without `dl_open`**, `AF_INET` + `AF_PACKET`); macOS resolves `libSystem.B.dylib` via `std/sys/ffi` (`__fcntl`/`__ioctl`, BPF L2). No DNS/HTTP expansion |
| **Entropy & Random** | `import "std/math/entropy";` / `import "std/math/rand";` | Cross-platform OS entropy `std/math/entropy`; decoupled PRNG `std/math/rand` (`SplitMix64`, `Xoshiro256**`, `deviceRandom*`) |
| **JSON, Profiling & Debug** | `import "std/text/json";` / `import "std/diag/prof";` / `import "std/diag/dbg";` | JSON parser/serializer, `ZPROF1` trace recorder, isolated debugger helpers (for `zxdb`) |
| **I/O Facade** | `import "std/io/io";` | Re-exports `std/io/console` and `std/io/fs`, plus `readTextInto`/`writeText`/`appendText` (`Result<int, IoError>`) |

> **Extracted & removed items**: `std/crypto` (`zx-crypto`), `Complex`/`Matrix` from `std/math/math` (`zx-matrix`), and `HttpRequestLine`/`parseHttpRequestLine` from `std/net/net` (`zx-http`) moved to `Zynx-Packages`. Legacy non-generic / deprecated helpers (`OptionInt`, `ResultInt`, `ResultStr`, `IntList`, `StrIntMap`, `IntChannel`, `lastDlError`) have been removed from `std/` (see [docs/stdlib.md](docs/stdlib.md) and [docs/roadmap-v07-migration.md](docs/roadmap-v07-migration.md)).

Local modules resolve `.zx` files or `mod.zm` directory manifests (e.g., `import "./utils";`), and `zynx.zm` declares local dependencies with `dep <alias> "<dir>";`.

---

## CLI & Companion Tools

```text
zynxc build   [--std-dir <dir>] [--target <name>] [--diag=short] [--no-import-opt] [--import-plan] ... <file.zx|file.zm> [-o <out>]
zynxc run     [--std-dir <dir>] [--target <name>] [--diag=short] ... <file.zx|file.zm> [-- <args...>]
zynxc lex     <file.zx>
zynxc parse   <file.zx>
zynxc explain <code>
zynxc --help | --version

# 6 companion tools shipped alongside zynxc
zxtest  --zynxc <bin> --std-dir <dir> --root <dir> [--opt] [--binfmt-verify] [--fixed-point]  # Native test runner (doctests, binfmt, fixed-point)
zxtest  --verify-binfmt [-q] [--allow-no-gnu-stack] [--allow-no-aslr] <file...>               # Pure-Zynx binary & .zp format verifier
zxfmt   [--write|--check|--verify] [--recursive|-r] <path...>                                 # Lossless CST source formatter (multi-path & recursive)
zxdoc   [--check|--deny-missing|--check-markers] <path> [-o <dir>]                            # API doc extractor & marker checker
zxdb    inspect|symbols|addr2line|run|dap ...                                                 # DWARF v4 debugger & DAP server
zxprof  chrome|flamegraph|summary <trace.zprof>                                               # Chrome Trace / FlameGraph profiler
zxpkg   pack|install|import|uninstall|deps|inspect|repair|verify|list|init|build|lock ...     # Offline local .zp tool (ZXD1 dep analysis, SemVer ranges, rollback on missing deps; no network)
```

> Note: Source inputs must explicitly end in `.zx` or `.zm`; extensionless tokens are treated as commands and fail with exit code `2` if unknown. `run` accepts the host target only and forwards program arguments after `-- <args...>` (`--strict` and `--unchecked` are `build`-only). Optimization defaults to `-O0` (`-O` aliases `-O2`); `-g` forces `-O0`. Pass `--reproducible` for reproducible PE32+/COFF timestamps.

| Exit Code | Meaning |
| --- | --- |
| `0` | Success |
| `1` | Lexical, syntax, module, semantic, or codegen diagnostic error |
| `2` | Invalid CLI usage or unsupported host/target combination |
| `3` | Input read or output write failure |

---

## Documentation

| Document | Description |
| --- | --- |
| [Formal Grammar](docs/grammar.md) | 43 keywords, operator precedence, and complete EBNF grammar |
| [Architecture & Design](docs/design.md) | Pipeline, x86-64/ARM64 backends, PE32+/ELF64/Mach-O, error codes, and determinism |
| [Standard Library Contract](docs/stdlib.md) | Error/ownership semantics, platform capability matrix, and known limitations |
| [Module Loader Spec](docs/module-loader.md) | `std/` search order, `.zm` manifests, and `std_hash` trust boundary (SSOT) |
| [Runtime Safety Semantics](docs/runtime-semantics.md) | Bounds/div-zero/overflow traps, `--unchecked`, and panic behavior |
| [Naming & Style Guide](docs/style.md) | Naming conventions, L0–L2 layering, and C-style freedom guarantees |
| [Comments & `zxdoc` Spec](docs/comments.md) | `//!`/`///` doc comments, marker tags, and tool integration |
| [ABI / Object Model / Generics ADRs](docs/adr-abi-v2.md) | [ABI v2 (current)](docs/adr-abi-v2.md) · [ABI v1](docs/adr-abi-v1.md) · [Object model](docs/adr-object-model.md) · [Generic types](docs/adr-generic-types.md) · [Generic constraints](docs/adr-generic-constraints.md) |
| [Async & ZIR Optimizer ADRs](docs/adr-async-await.md) | [`async`/`await` state machines](docs/adr-async-await.md) · [ZIR SSA optimizer](docs/adr-zir-optimizer.md) |
| [Release & Migration Guides](docs/release.md) | [SemVer & release workflow](docs/release.md) · [v0.7 migration notes](docs/roadmap-v07-migration.md) · [Changelog](CHANGELOG.md) |
| [Performance Baseline](docs/performance.md) | Reproducible measurements and optimization decisions |

---

## Project Layout

```text
.
├── bootstrap/             # stage0 lock manifest (bootstrap.lock) & guide (binaries are not committed; download from Release)
├── compiler_zx/           # Compiler source (`zynx.zm` + core/diag/lexer/ast/parser/sema/async_lower/import_plan/module/opt/zir/inline_asm_scan/native/* + main.zx)
├── lib/                   # Shared tool libraries (`zynx_syntax` CST/parser, `zynx_binfmt` reader/verifier, `zynx_compress` Huffman/RS-GF256, `zynx_pkg` paths)
├── std/                   # External standard library (38 `.zx` modules and 11 `.zm` manifests across 10 categories)
├── tools/                 # Companion tool sources (see CLI & Companion Tools)
├── benchmarks/            # Workload benchmarks (`matmul_1024.zx`, `tcp_echo.zx`, `poll_echo.zx`)
├── scripts/               # Bootstrap scripts, optional cross-check `scripts/verify_binfmt.py`, and DDC helpers
├── tests/                 # Example programs and differential test suite
└── docs/                  # Tutorials, grammar reference, ADRs, and architecture docs
```
*(The archived Rust seed compiler and differential oracle live in [`Zynx-Seed`](https://github.com/Zynx-Projects/Seed.git).)*

---

## Running Tests

```bash
# 3-stage bootstrap + fixed-point check + full tool & binary-format verification
bash scripts/bootstrap_selfhosted.sh

# Run the test suite directly (optional --opt --binfmt-verify / --fixed-point)
./target/bootstrap-native/zxtest --zynxc ./target/bootstrap-native/zynxc --std-dir std --root .

# Validate engineering markers (forbids bare TODO/FIXME and unknown tags)
./target/bootstrap-native/zxdoc --check-markers .

# Optional: DDC against the archived Rust seed (separate Zynx-Seed checkout required)
ZYNX_SEED_DIR=../Zynx-Seed bash scripts/ddc_check.sh
```

---

## Installers

Release packages bundle `zynxc` with the 6 companion tools, `std/`, `bootstrap.lock`, `README*`, and dual-license files, alongside portable archives and `stage0-zynxc-<target>`:

- **Windows x64 (NSIS)**: `zynx-<VER>-windows-x64-setup.exe` (`packaging/windows/build_nsis.ps1`)
  - Launches as `asInvoker`, supports per-user (`%LOCALAPPDATA%\Programs\Zynx`) and machine-wide (`C:\Program Files\Zynx`) installs with English/Simplified Chinese UI and optional `PATH` / `ZYNX_STD_DIR` registration.
  - Pass `--std-dir std` explicitly when running a portable checkout on a machine with `ZYNX_STD_DIR` set.
- **macOS ARM64 (`.pkg`)**: `zynx-<VER>-macos-arm64.pkg` (`packaging/macos/build_pkg.sh`)
  - Installs to `/usr/local/lib/zynx` with wrappers in `/usr/local/bin`; uninstall with `sudo /usr/local/lib/zynx/uninstall.sh`.
  - If Gatekeeper blocks an unsigned `.pkg`, right-click and choose *Open*, or clear quarantine first:
    ```bash
    xattr -d com.apple.quarantine zynx-<VER>-macos-arm64.pkg
    # or install from Terminal:
    sudo installer -pkg zynx-<VER>-macos-arm64.pkg -target /
    ```
- **Linux x64 / ARM64 (`.deb` / `.rpm`)**: `zynx_<PKG_VER>_<amd64|arm64>.deb`, `zynx-<PKG_VER>-1.<x86_64|aarch64>.rpm` (`packaging/linux/build_deb.sh`, `packaging/linux/build_rpm.sh`)
  - Installs to `/usr/lib/zynx` with wrappers in `/usr/bin` (static ELF64 binaries remain unstripped).
  - If a portable Zynx directory is also on `PATH`, the earlier entry takes precedence.

---

## License

`SPDX-License-Identifier: MIT OR Apache-2.0`

Copyright (c) 2026 Zynx-Projects, CreationWong, and contributors

This project (including `bootstrap/seed-compat/v0/`; the standalone `Zynx-Seed` archive ships its own copy of the same dual license) is dual-licensed under either the [MIT License](LICENSE-MIT) or the [Apache License, Version 2.0](LICENSE-APACHE), at your option (see [LICENSE](LICENSE)). See [TRADEMARK.en.md](TRADEMARK.en.md) for trademark and brand usage policy.

**Compiler Output Clarification**: Programs compiled with `zynxc`, including any standard library code incorporated into them, are not subject to this license and may be distributed under any terms, without attribution.
