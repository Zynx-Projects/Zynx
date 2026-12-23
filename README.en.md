# Zynx

[中文](README.md) | [English](README.en.md)

**Zynx** (`/zɪŋks/`) is a statically compiled systems programming language designed for low-level tooling, portable standalone binaries, and reproducible self-hosted builds.

Zynx ships with a **hand-written, zero-dependency native compiler (`x86-64` & Apple Silicon `arm64`)** that **directly produces runnable Windows PE32+ (`.exe`), static Linux ELF64, and ad-hoc signed macOS ARM64 Mach-O executables**—no C compiler, no external assembler, no external linker, and no `codesign` required. Its **self-hosting bootstrap chain** from a pinned `stage0` is verified to a byte-identical SHA-256 fixed point (`stage2 == stage3`).

- **File extensions**: `.zx` (source code) · `.zm` (project/module manifests `zynx.zm` / `mod.zm` / `std.zm`) · `.zp` (native Zynx precompiled package)
- **Toolchain CLI**: `zynxc` (self-hosted native compiler) · `zxtest` / `zxfmt` / `zxdoc` / `zxdb` / `zxprof` / `zxpkg` (pure-Zynx toolchain)

---

## Highlights

- **Zero-Toolchain Native Backend**: Produces hand-encoded x86-64 / ARM64 machine code and deterministic PE32+ / static ELF64 / Mach-O binaries directly by default (Windows imports only OS `kernel32.dll` with full-chain UTF-8 console/path/argument support; Linux invokes raw kernel `syscall`s with zero shared libraries; macOS ARM64 emits 16 KiB-aligned Mach-O with `LC_DYLD_CHAINED_FIXUPS` and built-in SHA-256 ad-hoc `LC_CODE_SIGNATURE` linking only `/usr/lib/libSystem.B.dylib`).
- **Minimal Core + Verifiable External Standard Library**: All 43 keywords are implemented in `v0.1.0`; console formatting (`printf`), generic containers (`Option<T>`, `Result<T, E>`, `Vec<T>`), filesystem, and process helpers live in the external pure-Zynx `std/` library resolved deterministically via `--std-dir` > `ZYNX_STD_DIR` > `zynx.zm` > `<exe_dir>/std` (and up to four parent directories of the executable) > `./std` (source-ancestor search is removed; see [module-loader.md](docs/module-loader.md)). Bootstrap/CI scripts enforce `std_hash` in `bootstrap/bootstrap.lock` on the repo `std/` tree, while explicit caller overrides (`--std-dir` / `ZYNX_STD_DIR`) remain caller-controlled.
- **Modern Systems Syntax (v0.5.0)**: Compile-time monomorphized generic functions and generic `struct<T>` / `enum<T>` / `class<T>`, `try` error propagation with `Result<T, E>` (running LIFO `defer` and RAII destructors on normal exit and `try` early return; runtime traps `101` and `panic` `1` do **not** unwind the stack or run `defer`/destructors), checked slice/string bounds and div/mod-by-zero/`INT_MIN / -1` runtime traps (opt-out via `--unchecked`; raw pointer `*T` indexing and dangling accesses follow C semantics and are **unchecked**), `--strict` mode rejecting implicit variable declarations (`E0243`), `class`/`interface`, capturing closures `Fn`, variadic `...T`, boxed `any`, tagged `enum`s with exhaustive `match`, slices `[]T`, multi-return tuples, and lexical LIFO `defer`.
- **Low-Level Control & Ergonomics (Phase A–G)**: Built-in fixed-width numeric types (`i8`/`i16`/`i32`/`u16`/`u32`/`u64`/`f32`, aliases `i64`/`f64`), `@repr(C)` struct layout, compile-time `@error("EUXXX", "msg");` user diagnostics, default and named call arguments (`name: value`), `this`-receiver extension functions, destructuring `val (a, b) = ...;`, postfix `!!` unwrap (`Option<T>` / `*T` / `[]T`), conservative `may-be-freed` `delete` diagnostics (`E0244` double delete / `E0245` use-after-delete, merged across `if`/`else`/`match` branches; no alias tracking), escaping `this`-capture warning (`W0202`), `std/ffi` dynamic loading and C ABI trampolines, and `std/net` TCP/UDP (all three targets). Preserves C-style freedom alongside progressive `camelCase` conventions (see [style.md](docs/style.md) and [comments.md](docs/comments.md)).
- **Modular Rust-Free Self-Hosting & DDC Trust Chain**: The self-hosted native compiler is split cleanly under [`compiler_zx/zynx.zm`](compiler_zx/zynx.zm) (`core`, `diag`, `lexer`, `ast`, `parser`, `sema`, `module`, `native/*`, `main.zx`) and bootstraps without Rust or `cc` from the pinned `bootstrap/stage0/` trust anchor to a fixed point (`sha256(stage2) == sha256(stage3)`). `scripts/ddc_check.sh` cross-checks against the archived Rust seed in [`Zynx-Seed`](https://github.com/Zynx-Projects/Seed.git) for Diverse Double-Compilation verification.

---

## Quick Taste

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
> With input `World`, this prints: `Hello, Zynx World! score = 84`.

---

## Quick Start

### Prerequisites

- **Rust-free default build**: Reproducible 3-stage self-hosted build starts from the pinned `bootstrap/stage0/` trust anchor verified against `bootstrap/bootstrap.lock` — no Rust toolchain and no C compiler required.
- **Optional seed comparison**: Rust stable (`cargo`, `rustc`, zero third-party crates) is only needed for DDC comparison or maintaining the archived seed. Check out [`Zynx-Seed`](https://github.com/Zynx-Projects/Seed.git) separately; this repository is not a Cargo workspace.
- **Supported hosts**: Windows x86-64, Linux x86-64, macOS Apple Silicon (ARM64). Other hosts fail explicitly; use `--target` to cross-compile, and note that `run` executes host-target binaries only.

> The binaries under `bootstrap/stage0/` are gitignored and are not committed. For the first build, obtain `stage0-zynxc-<target>` from the release artifacts and place it at `bootstrap/stage0/zynxc-<target>` (`.exe` on Windows), or pass `--stage0 <path>` / set `ZYNX_STAGE0=<path>`. The script verifies its SHA-256 against `bootstrap/bootstrap.lock`.

### 1. Build & Bootstrap the Pure Zynx Native Compiler (`zynxc`)

With a single command and **zero C compiler / zero Rust toolchain** (the script clears `PATH` during compiler stages), reproduce `stage0 → zynxc_1 → zynxc_2 == zynxc_3`:

```powershell
# Windows (Rust-free stage0 bootstrap)
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/bootstrap_selfhosted.ps1

# Linux / macOS (Rust-free stage0 bootstrap)
bash scripts/bootstrap_selfhosted.sh
```

The verified standalone **pure-Zynx native compiler** is written to:
- Windows: `target/bootstrap-native/zynxc.exe`
- Linux: `target/bootstrap-native/zynxc`
- macOS: `target/bootstrap-native/zynxc`

The canonical compiler is published only after every behavioral and differential check passes; a failed run leaves the previous canonical artifact untouched.

### 2. Compile and Run Examples

```powershell
# Compile and run Hello World with zero C compiler
.\target\bootstrap-native\zynxc.exe run tests/hello.zx

# Run the interactive console I/O demo
.\target\bootstrap-native\zynxc.exe run tests/console_demo.zx
```

### 3. Cross-Compile Native Windows & Linux Executables

```powershell
# Build a Windows x86-64 PE32+ console executable
.\target\bootstrap-native\zynxc.exe build --target windows-x64 tests/hello.zx -o hello_win.exe

# Build a static Linux x86-64 ELF64 executable
.\target\bootstrap-native\zynxc.exe build --target linux-x64 tests/hello.zx -o hello_linux

# Build a self-signed macOS Apple Silicon ARM64 Mach-O executable
./target/bootstrap-native/zynxc build --target macos-arm64 tests/hello.zx -o hello_macos
```

---

## Standard Library Modules

All standard modules are implemented in pure Zynx inside an external `std/` directory and loaded via `import "std/<name>";`, so `std/` can be updated independently without rebuilding the compiler. Search order, `.zm` manifests, and the `std_hash` trust boundary are specified only in [module-loader.md](docs/module-loader.md):

| Module | Import | Provided APIs |
| --- | --- | --- |
| **Console I/O** (optional) | `import "std/console";` | `printf` (recommended: `printf(x)` / `printf("{x}")` / `printf("{}", x...)`), `println`, `eprintln`, `print`, `eprint`, `input`, `read_line`, `read_byte` |
| **Files & Directories** | `import "std/fs";` / `import "std/dir";` | `read_file`, `try_read_file`, `write_file`, `append_file`, `file_exists`, `file_size`, `mkdir_all`, `read_dir`, `remove_dir_all`, `getcwd`, `chdir` |
| **Memory, Arenas & Paths** | `import "std/mem";` / `import "std/arena";` / `import "std/rc";` / `import "std/path";` | `alloc`/`realloc_bytes`/`copy_bytes`/`free`/`str_free` plus L2 helpers (`allocArray<T>`, `allocZeroed<T>`, `allocBytesAligned`, `sliceFromParts<T>`), RAII `Arena`, library `Rc<T>`/`Arc<T>`, `path_join`/`path_basename`/`path_dirname`/`path_ext` |
| **OS, Process & Time** | `import "std/os";` / `import "std/process";` / `import "std/time";` | `os_id`, `arch_id`, `arg_count`, `arg_get`, `env_get`, `panicCode`, `run_cmd`, `run_capture`, `ProcessOutput`/`runProcessInto`, `clock_monotonic_ns`/`monotonicNs`/`wallClockUnixSec`/`wallClockNs`/`unixToUtcDateTime`/`formatRfc3339*` |
| **Concurrency & Async** | `import "std/sync";` / `import "std/thread";` / `import "std/async";` | `AtomicInt`, `Mutex`, RAII `Lock`, `WaitGroup`, `spawn_thread`/`join_thread`, `IntChannel`, cooperative `Executor` |
| **Containers, Math & Scope** | `import "std/option";` / `import "std/result";` / `import "std/vec";` / `import "std/string";` / `import "std/collections";` / `import "std/math";` / `import "std/scope";` | Generic `Option<T>`, `Result<T, E>`, RAII `Vec<T>` (with `asSlice`)/`String`/`StringBuilder`/`Deque<T>`/`RingBuf<T>`/`BitSet`/`HashMap<K, V>`, string helpers (`indexOf`/`strDup`/`split`/`join`/`replace`/`parseInt`/`parseFloat`/`formatFloat`), IEEE-754 math (`sin`/`cos`/`tan`/`atan`/`atan2`/`exp`/`log`/`log2`/`pow`/`floor`/`ceil`/`round`/`fmod`/`isnan`/`isinf`), scope helpers `let`/`also`/`run` (legacy `Complex`/`Matrix`/`OptionInt`/`ResultInt`/`ResultStr`/`IntList`/`StrIntMap` deprecated) |
| **FFI & Basic Networking** | `import "std/ffi";` / `import "std/net";` | `dl_open`/`dl_sym`/`dl_close`/`ffi_call6`, basic C/S & TCP/UDP (`TcpListener`/`TcpStream`/`UdpSocket` with `recvFrom`/`tcpConnectTimeout`/timeouts/non-blocking/`pollFds`/`pollOne`/`parseIpv4`), and Layer-2 primitives (`MacAddr`/`EthHeader`/`parseMac`/`encodeEthHeader`/`decodeEthHeader`/`ifaceIndex`/`ifaceMacAddr`/`L2Socket`); no DNS/HTTP expansion (legacy `parseHttpRequestLine` deprecated) |
| **Entropy, Random & Crypto** | `import "std/entropy";` / `import "std/rand";` / `import "std/crypto";` | Cross-platform OS entropy `std/entropy`, decoupled PRNG `std/rand` (`SplitMix64`, `Xoshiro256**`, `deviceRandom*`); `std/crypto` (Tier 1 unaudited) is frozen/deprecated in v0.6 pending migration to `zx-crypto` in v0.7 (see [stdlib.md](docs/stdlib.md)) |
| **JSON, Profiling & Debug** | `import "std/json";` / `import "std/prof";` / `import "std/dbg";` | Pure-Zynx JSON parser/serializer, `ZPROF1` trace recorder, isolated debugger helpers (for `zxdb` only) |
| **I/O Facade** | `import "std/io";` | Re-exports `std/console` and `std/fs`, plus `readTextInto`/`writeText`/`appendText` (`Result<int, IoError>`) |

See the [standard library contract](docs/stdlib.md) for error semantics, string ownership, platform differences, and known limitations.

Local modules resolve `.zx` files or `mod.zm` directory manifests (e.g., `import "./utils";` checks `utils.zx` then `utils/mod.zm`), and `zynx.zm` supports named local dependencies via `dep <alias> "<dir>";`.

---

## CLI Reference

```text
zynxc build [--std-dir <dir>] [--target windows-x64|linux-x64|macos-arm64] [-g|--debug] [--timings] [--profile <trace>] [--strict] [--unchecked] [--emit=obj|--lib=static|--lib=dynamic|--lib=zp] [--emit-header <path.h>] [-L <dir>] [-l <lib>] <file.zx|file.zm> [-o <out>]
zynxc run   [--std-dir <dir>] [--target windows-x64|linux-x64|macos-arm64] [-g|--debug] [--timings] [-L <dir>] [-l <lib>] <file.zx|file.zm>
zynxc lex   <file.zx>
zynxc parse <file.zx>
zynxc --help | --version

# Pure-Zynx standalone tools (built by self-hosted zynxc)
zxtest  --zynxc <bin> --std-dir <dir> --root <dir>     # Native test runner (incl. std/ /// doctests)
zxfmt   [--write|--check|--verify] <file.zx>           # Lossless CST source formatter (comment rules)
zxdoc   [--check|--deny-missing|--check-markers] <path> [-o <dir>] # API doc extractor & marker checker
zxdb    inspect|symbols|addr2line|run|dap ...          # DWARF v4 debugger & DAP server
zxprof  chrome|flamegraph|summary <trace.zprof>        # Chrome Trace / FlameGraph profiler
zxpkg   init|build|pack|verify ...                     # Package manager & incremental build cache
```

> Note: Source inputs must explicitly end in `.zx` or `.zm`; any extensionless token is treated as a command name and fails with exit code `2` if unknown. `run` accepts the host target only; use `build` for cross-compilation. `run` does not forward program arguments yet — `build` first and invoke the produced binary directly if you need `argv`.

| Exit Code | Meaning |
| --- | --- |
| `0` | Success |
| `1` | Lexical, syntax, module, semantic, or codegen diagnostic error |
| `2` | Invalid CLI usage, or unsupported host/target combination |
| `3` | Input read or output write failure |

---

## Documentation

| Document | Description |
| --- | --- |
| [Formal Grammar](docs/grammar.md) | 43 keywords, operator precedence, and complete EBNF grammar |
| [Architecture & Design](docs/design.md) | Compiler pipeline, native x86-64/ARM64, PE32+ / ELF64 / Mach-O, error codes, and determinism |
| [Standard Library Contract](docs/stdlib.md) | Error/ownership semantics, platform capability matrix, and known limitations |
| [Module Loader Spec](docs/module-loader.md) | `std/` search order, `.zm` manifests, and `std_hash` trust boundary (SSOT) |
| [Runtime Safety Semantics](docs/runtime-semantics.md) | Bounds/div-zero/overflow traps, `--unchecked`, and panic behavior |
| [Naming & Style Guide](docs/style.md) | Naming conventions, L0–L2 layering, and C-style freedom guarantees |
| [Comments & `zxdoc` Spec](docs/comments.md) | `//!`/`///` doc comments, marker tags, and `zxfmt`/`zxdoc`/`zxtest` integration |
| [ABI / Object Model / Generics ADRs](docs/adr-abi-v1.md) | [ABI v1](docs/adr-abi-v1.md) · [Object model](docs/adr-object-model.md) · [Generic types](docs/adr-generic-types.md) |
| [Performance Baseline](docs/performance.md) | Reproducible historical measurements, interpretation, and optimization decisions |

---

## Project Layout

```text
.
├── bootstrap/             # Pinned stage0 lock manifest (bootstrap.lock) & regeneration guide
├── compiler_zx/           # Modular pure-Zynx native compiler (`zynx.zm` + pipeline modules)
├── lib/                   # Shared pure-Zynx libraries (`zynx_syntax` CST/parser, `zynx_binfmt` ELF/PE/Mach-O/DWARF reader)
├── std/                   # External pure-Zynx standard library (26 modules incl. arena/rc/math/scope/ffi/net + std.zm)
├── tools/                 # Standalone pure-Zynx tools (`zxtest`, `zxfmt`, `zxdoc`, `zxdb`, `zxprof`, `zxpkg`)
├── benchmarks/            # Workload benchmarks (`matmul_1024.zx`, `tcp_echo.zx`)
├── scripts/               # Self-hosted bootstrap scripts, DDC, and archive helpers
├── tests/                 # Example programs (`hello.zx`, `console_demo.zx`) & differential test suite
└── docs/                  # Grammar reference, ABI/object-model ADRs & architecture docs
```
*(The archived Rust seed compiler and differential oracle live in [`Zynx-Seed`](https://github.com/Zynx-Projects/Seed.git).)*

---

## Running Tests

```bash
# Rust-free 3-stage self-hosted bootstrap + fixed-point check + full zxtest/zxfmt/zxdoc/zxdb/zxprof/zxpkg suite
bash scripts/bootstrap_selfhosted.sh

# Run the pure-Zynx test suite directly (add --fixed-point to re-check the 3-stage fixed point)
./target/bootstrap-native/zxtest --zynxc ./target/bootstrap-native/zynxc --std-dir std --root .

# Validate engineering markers (one file or directory per call; forbids bare TODO/FIXME and unknown tags)
./target/bootstrap-native/zxdoc --check-markers .

# Optional: DDC against the archived Rust seed (requires a separate Zynx-Seed checkout)
ZYNX_SEED_DIR=../Zynx-Seed bash scripts/ddc_check.sh
```

---

## Installers

Release assets ship the 6 core tools (`zynxc`, `zxtest`, `zxfmt`, `zxdoc`, `zxdb`, `zxprof`), `std/`, `bootstrap.lock`, `README*`, and dual-license files by default, alongside portable archives and raw `stage0-zynxc-<target>` binaries (`zxpkg` is omitted from default user installs while no official package server exists, and remains built from source and tested in CI for local `ZYNXLOCK2` / `.zp` workflows):

- **Windows x64 (NSIS)**: `zynx-<VER>-windows-x64-setup.exe` (`packaging/windows/build_nsis.ps1`)
  - Launches as `asInvoker` (no UAC prompt for per-user installs under `%LOCALAPPDATA%\Programs\Zynx`), supports machine-wide installs under `C:\Program Files\Zynx` via elevated relaunch, English/Simplified Chinese UI, and safe `PATH` + `ZYNX_STD_DIR` updates (for bare `zynxc` in `cmd.exe`).
  - When running a portable dev checkout on a machine where `ZYNX_STD_DIR` is set, pass `--std-dir std` explicitly.
- **macOS ARM64 (`.pkg`)**: `zynx-<VER>-macos-arm64.pkg` (`packaging/macos/build_pkg.sh`)
  - Installs to `/usr/local/lib/zynx` with wrappers in `/usr/local/bin`; uninstall with `sudo /usr/local/lib/zynx/uninstall.sh`.
  - If Gatekeeper blocks an unsigned downloaded `.pkg`, right-click and choose *Open*, or clear quarantine first:
    ```bash
    xattr -d com.apple.quarantine zynx-<VER>-macos-arm64.pkg
    # or install from Terminal:
    sudo installer -pkg zynx-<VER>-macos-arm64.pkg -target /
    ```
- **Linux x64 (`.deb` / `.rpm`)**: `zynx_<PKG_VER>_amd64.deb`, `zynx-<PKG_VER>-1.x86_64.rpm` (`packaging/linux/build_deb.sh`, `packaging/linux/build_rpm.sh`)
  - Installs to `/usr/lib/zynx` with wrappers in `/usr/bin` (static ELF64 binaries preserved unstripped).
  - If a portable Zynx directory is also on `PATH`, whichever entry appears earlier takes precedence over `/usr/bin`.

---

## License

`SPDX-License-Identifier: MIT OR Apache-2.0`

Copyright (c) 2026 Zynx-Projects, CreationWong, and contributors

This project (including `bootstrap/seed-compat/v0/`; the standalone `Zynx-Seed` archive ships its own copy of the same dual license) is dual-licensed under either the [MIT License](LICENSE-MIT) or the [Apache License, Version 2.0](LICENSE-APACHE), at your option (see [LICENSE](LICENSE)). See [TRADEMARK.md](TRADEMARK.md) for trademark and brand usage policy.

**Compiler Output Clarification**: Programs compiled with zynxc, including any standard library code incorporated into them, are not subject to this license and may be distributed under any terms, without attribution.
