# Changelog

All notable changes to Zynx are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning 2.0.0](https://semver.org/) (see [docs/release.md](docs/release.md)). Git tags use a leading `v` (e.g., `v0.5.0`), while section headings omit `v` to match `.zm` manifests.

## [Unreleased]

## [0.7.2] - 2027-01-02

### Changed / Removed
- **Strict `std/net/net` vs `zx-net` boundary** (`std/net/net.zx`, `scripts/check_net_boundary.py`, `tests/cases/051_std_net_ergonomics.{zx,out}`, `Agent.md`, `docs/stdlib.md`):
  - Restricted `std/net/net.zx` strictly to lowest-level OS socket, `sockaddr`, option, `shutdown`, `poll`, L2 Ethernet/BPF, and stateless IP/CIDR/MAC primitives (`2,685 -> 2,381` lines); dropped hidden `TcpStream` line-buffer state and `std/time/time` import.
  - **Breaking removal** (shipped as `0.7.2` per maintainer release-tag override; SemVer `0.y.z` nominal recommendation is `0.8.0`): removed `TcpStream.{sendAllRaw,sendAll,sendAllTimeout,recvSome,recvExact,readLine,localPort}`, `TcpListener.{bind,bindWithBacklog,acceptStream,localPort}`, `UdpSocket.{bindStr,localPort}`, `tcpConnectSocketAddr`, and `tcpConnectAddr`. High-level application networking belongs in `Zynx-Packages/packages/zx-net`.
  - Added `scripts/check_net_boundary.py` allowlist checker (144 scoped `pub` symbols).
- Updated `bootstrap/bootstrap.lock` `std_hash` to match the updated `std/` tree.

## [0.7.1] - 2027-01-02

### Added
- **3-stage non-recursive import optimization pipeline** (`compiler_zx/{import_plan,ast,parser,module,main}.zx`, `docs/module-loader.md`):
  - Replaced linear module/alias/visited/loading/manifest lookups with O(1) open-addressing hash indexes (preserving deterministic registration order) and added single-compile positive/negative caches for env vars, executable dir, path probes, `std/` lookup, third-party package lookup, and `zynx.lock` hashes.
  - Added iterative `Scan -> Optimize -> Materialize` loading with hard guardrails (`IMP_MAX_NODES=4096`, `IMP_MAX_EDGES=16384`, `IMP_MAX_DEPTH=128`), zero-AST deterministic cycle reporting, `.zp` header-only conflict detection, prelude folding, in-place `g_items` compaction, and conservative `std/*/mod.zm` umbrella pruning (default ON for executables; opt out with `--no-import-opt`; inspect with `--import-plan`; disabled for `.zp` and `--lib=*`).
- **`ZPX1` `ZXD1` dependency metadata & `zxpkg` completeness analysis** (`compiler_zx/native/zp.zx`, `lib/zynx_binfmt/verify.zx`, `tools/zxpkg/main.zx`):
  - Added backward-compatible non-critical `ZPX1` Section 3 Header Ext TLV `ZXD1` (`tag = 1`, verified in `bv_verify_zxd1`) with legacy `ZXB1`/`ZXA1` fallback.
  - Added `zxpkg deps [--tree|--optimize|--json|--include-std|--no-system-pkgs|--strict|--check]` with SemVer 2.0 range expressions (`^`, `~`, `>=`, `<=`, `>`, `<`, `=`, `==`, `*`, comma/space AND), cycle/conflict/tamper checks, and minimal-import suggestions.
  - `zxpkg install`/`import` now block and roll back directory, `zynx.lock`, and `zynx.zm` updates on missing/incompatible required dependencies (optional `@dep`/`@bind` warn only; override with `--no-deps-check`); `zxpkg verify` gained `--no-deps-check`/`--strict`; `zxpkg uninstall` warns on reverse dependents; `zxpkg inspect` reports `ZXD1` dependencies.
- **32-bit inline `@asm("x86"|"arm")` support** (`compiler_zx/{inline_asm_scan,parser,explain,sema}.zx`, `compiler_zx/native/{inline_asm_x86,inline_asm_arm32,inline_asm_thumb2,codegen_x86,codegen_arm32,codegen_thumb2}.zx`, `tests/asm/{x86,arm,invalid_x86,invalid_arm}/`, `tools/zxtest/main.zx`, `docs/{adr-32bit,design,grammar}.md`):
  - Added i386 `@asm("x86")` (live-verified on WOW64 `windows-x86`; `linux-x86` ELF32 structurally verified) and ARMv7 `@asm("arm")` (A32 `linux-arm` and Thumb-2 T32 `windows-arm`, structurally and DWARF verified), with core integer/control-flow/memory/barrier ops and raw directives (`.byte`/`.word`/`.dword`/`.inst`/`.align`).
- **`linux-arm` runtime & codegen upgrades (`38ca423`)** (`compiler_zx/native/{arm32_asm,codegen_arm32,runtime_arm32,runtime_linux_arm}.zx`): implemented `clone`/`futex` threads, `run_capture`, `ffi`/`dl`, OOP RTTI, `Result` `main`, `try`/`defer`, and 64-bit float casts (pending ARMv7 Linux host/QEMU runtime verification).

### Fixed
- **Std-internal `W0108` exemption, 32-bit `timeval`, ARM `copy_mem`, and `E0401` attribution (`2467388`)** (`compiler_zx/{ast,module}.zx`, `compiler_zx/native/{codegen_arm32,codegen_arm64,codegen_thumb2,codegen_x64}.zx`, `std/net/net.zx`, `tools/zxtest/main.zx`): exempted `std/`-internal legacy compatibility imports (including `mod.zm`, implicit prelude, transitive `std/` deps, and `imp_plan_run` Stage 3 materialization with `diag_set_mod` attribution) from leaking `W0108` while keeping `W0108` active for user files under directories named `std/`; added 8-byte `timeval` on 32-bit Linux; fixed `dst_reg == R9` aliasing in ARM32/Thumb-2 `copy_mem`; added `diag_set_mod` for `E0401` on x64/ARM64.
- **Win64 `xrt_rename_file` return value** (`compiler_zx/native/runtime_windows_x64.zx`): fixed fallthrough into `rn_bad` (`rax = 0`) after successful `MoveFileExW` by returning `1` and jumping to `rn_out`.
- **Deep-copy slices in `zxpkg` dependency graph** (`tools/zxpkg/main.zx`): prevented use-after-free garbage bytes and false `SHA_MISMATCH` reports after temporary buffer release.
- **Self-compile `imp_opt` short-circuit** (`compiler_zx/import_plan.zx`): skipped live-symbol harvesting when no `std/*/mod.zm` umbrella exists.

## [0.7.0] - 2026-12-31

> **Release summary**: Consolidates `0.7.0-alpha.1` and `0.7.0-alpha.2` plus all WASM32, 32-bit, overflow-safety, diagnostic UX, library-mode, DWARF, and formatter improvements into the formal **`v0.7.0`** release.

### Added
- **Diagnostic UX overhaul (`compiler_zx/{diag,explain,sema,parser,module,async_lower,main}.zx`, `tools/*/main.zx`)**:
  - Added source snippets (`| line` + caret `^`, tab expansion, long-line windowing), multi-location related `note:` snippets (up to 10 code lines per diagnostic), relative `/` path normalization, diagnostic deduplication, summary line (`error: aborting due to N errors`), `--diag=short`, and default 1-line `help:` fixes on errors.
  - Added `zynxc explain <code>` covering all `E0xxx`, `W0xxx`, and `EUxxx` codes.
  - Enriched messages with expected/found types (`sema_ty_display`), expected/found arg counts, missing enum match variants, `did you mean` for `E0200` and `--target`, `found '<tok>'` in parser errors, friendly `->` return-type hint, and `TY_ERROR` cascade suppression.
  - Grouped `zynxc --help` / `build --help` / `run --help`, echoed invalid targets with all 10 supported names, and unified tool error prefixes to `<tool>: error: <msg>`.
  - Added `.msg` golden assertion support in `tools/zxtest/main.zx` and golden tests for `004_type_mismatch`, `enum_not_exhaustive`, `ambiguous_type`, `use_after_move_branch`, and `arrow_return_hint`.
- **WebAssembly backends (`wasm32-browser` & `wasm32-wasi`), self-hosted `zynxc.wasm`, and Playground** (`compiler_zx/native/{wasm_enc,runtime_wasm,codegen_wasm}.zx`, `std/sys/wasm_rt.zx`, `web/`, `tools/zxtest/main.zx`, `docs/adr-wasm.md`): pure-Zynx `.wasm` binary generation (zero external toolchain) supporting shadow-stack ABI, boxed captures, variadic `any` auto-boxing, thunk coercion for `call_indirect`, `TypeInfo` / `EX_IS` runtime type checks, vtable indexing, `super(...)` constructor chaining, `Result` `main` `_start`, drop flags/dtor plans/drop glue, WASI FS/env and `env_get` caching, `zxtest --wasm` (incl. `052_overflow_regressions`, `053_wasm_opt_target_prune`, `054_wasm_vtable_and_result_main`), zero-dependency Web Worker `web/playground/` (Stop/Timeout, cached `WebAssembly.Module`, `#code=` sharing & `?embed=1`), and verified self-hosted `zynxc.wasm` fixed point (`gen2 == gen3`).
- **Pure 32-bit host backends (`windows-x86`, `linux-x86`, `linux-arm`, `windows-arm`)** (`compiler_zx/native/{x86_asm,runtime_x86,runtime_linux_x86,runtime_windows_x86,codegen_x86}.zx`, `compiler_zx/native/{arm32_asm,runtime_arm32,runtime_linux_arm,codegen_arm32}.zx`, `compiler_zx/native/{thumb2_asm,runtime_windows_arm,codegen_thumb2}.zx`, `compiler_zx/native/{binfmt,dwarf,mod.zm}`, `compiler_zx/main.zx`, `lib/zynx_binfmt/{reader,verify}.zx`, `std/diag/dbg.zx`, `tools/zxdb/cli_run.zx`, `docs/adr-32bit.md`):
  - `g_ptr_size = 4` data model keeping `int`/`i64`/`u64`/`float`/`f64` 64-bit and preserving `str`(16B)/`[]T`(24B)/`any`(24B) field offsets.
  - **`windows-x86` (PE32 `0x014C`)**: live-verified on WOW64 with `gen1 == gen2 == gen3` self-host fixed point, all 7 tools compiled, 49 passing runtime tests, Win32 `CONTEXT` + `zxdb run --break main` live breakpoint debugging, pipe-capturing `run_cmd_capture_raw`, and `16 MiB` reserve / `8 MiB` commit PE32 stack sizing.
  - **`linux-x86` (static ELF32 `EM_386`)**: live-verified on Debian 13 `x86_64` `CONFIG_IA32_EMULATION=y` with `clone`/`futex` threads, slab spinlock, `dir` handles, `run_cmd_capture_raw`, `fchmod`, OOP/RTTI, `try`/`defer`, `INT_MIN` trap, self-host fixed point, and `zxtest --opt --binfmt-verify` (`214/0`).
  - **`linux-arm` (static ELF32 `EM_ARM` EABI5 hard-float)** & **`windows-arm` (Thumb-2 PE32 `0x01C4`, `IMAGE_REL_BASED_THUMB_MOV32`, LSB=1 entry)**: all 7 tools built, `zxtest --verify-binfmt` and `-g` DWARF v4 verified structurally (pending native ARMv7 host / QEMU runtime execution).
- **32-bit bootstrap detection & `v0.7.0` anchor docs** (`scripts/bootstrap_selfhosted.{sh,ps1}`, `bootstrap/README.md`): detects `i386`/`i686`/`armv7l` and 32-bit PowerShell hosts and documents the `v0.7.0` 32-bit stage0 anchor procedure.
- **Overflow-safe math & repo-wide overflow fixes** (`std/math/math.zx`, `tests/cases/{051_checked_math,052_overflow_regressions}.*`): added `checkedAdd`/`Sub`/`Mul`/`Div`/`Rem`/`Neg`/`Abs` returning `Option<int>` plus exact signed `divCeil`/`divFloor`.
- **Rust + C dual `import` syntax, `mod.zm` directory re-exports & opt-out `std::core` prelude** (`compiler_zx/{ast,parser,module,sema,main}.zx`, `std/*/mod.zm`, `tests/cases/050_import_ergonomics.*`): `import std::{...};`, `import "std/core";`, `import "std/core" as { ... };`, and `--no-prelude` / `ZYNX_NO_PRELUDE=1`.
- **Target-native Internal ABI v2 & ARM64 optimizations** (`compiler_zx/native/*`, `docs/adr-abi-v2.md`, `docs/performance.md`): register-passing ABI v2 across all four 64-bit targets, split OS runtimes, ARM64 `ART_CAT_*` stub pruning, Linux ARM64 vDSO `DT_GNU_HASH`, NEON `2d` AXPY and `4x8` matmul (`--fp-contract=off|fast`), `--page-size 4096|16384|65536`, `--target-cpu`, and `--target-feature`.
- **Native code-size & reproducibility improvements**: all-zero PE32+ `.data` as BSS, `xin_gc_rodata()`, `os_id()`/`arch_id()` folding in `-O2` (preserving target pruning across `-O1..-O3`), dropping unreferenced `@export("c")` in executables, and `--reproducible`.
- **8-section `ZPX1` precompiled packages (`ZXB1` + `ZXI1` + `ZHF1` + `ZXC1` + `ZPE1`) & 3-scope `zxpkg`**: package-level optimization (default `-O2`), varint `ZXB1` AST (skipping `lex`/`parse`), `ZXI1` interface table (`zxpkg inspect`), Canonical Huffman `ZHF1`, triple SHA-256 + `RS-GF256` 1%–10% recovery (`--recovery`, `zxpkg repair`, `--auto-repair`), optional `--with-source` `ZXA1`, Project/User/Global scopes (`install`/`uninstall`/`--all`), and `--no-system-pkgs` / `ZYNX_NO_SYSTEM_PKGS=1`.
- **Multiline raw strings & Unicode escapes**: `r"..."`/`r#"..."#` (up to 255 `#`) and `\uXXXX`/`\u{H...}`.
- **Expanded categorized `std/` (Scheme A2, 38 modules)**: organized into 10 categories (`core`, `collections`, `text`, `io`, `sys`, `net`, `sync`, `time`, `math`, `diag`) with `W0108` legacy alias compatibility; added `std/collections/sort`, `std/sys/sys`, IPv4/IPv6/CIDR/MAC in `std/net/net`, `Duration`/TZif/`TimeZone`/ISO tokens in `std/time/{time,tzdata}`, linear-time Thompson NFA `std/text/regex`, `std/text/charset`, and `std/text/i18n`.
- **Resource safety & CLI ergonomics**: `E0252` use-after-move with runtime `drop_flag`, `E0253` return-local-addr, `E0254` escaping bare `this`, `async` cancellation drop tracking, and `zynxc run -- <args>` forwarding.

### Changed
- **Breaking (`ZPX1` package format)**: replaced legacy dual-plaintext `.zp` layout with 8-section `ZPX1` (`ZPE1` footer). Legacy `.zp` packages fail with `E0108` and must be repacked with `zxpkg pack`.
- **PE32+/COFF timestamp default**: defaults to current Unix wall-clock timestamp; pass `--reproducible` to zero it for byte-identical reproducible builds.

### Fixed
- **Library-mode prelude pruning & self-contained `panic_loc` (`2f2fdb6`)**: pruned unused implicit prelude and transitive deps in `--emit=obj` / `--lib=static|dynamic` across `-O0..-O3`, and emitted self-contained `panic_loc` trap/exit-101 stubs on x64 and ARM64.
- **DWARF function-header line entries (`2f2fdb6`)**: recorded entry-offset line entries on x64, ARM64 (incl. ZIR), and Thumb-2.
- **`zxfmt` spacing fixes (`2f2fdb6`)**: fixed `} else`, `Option<*T>`, `*(expr)`, `-(expr)`, `*[]T`, `fn(...)`, and nested generic `>>` formatting.
- **`ZXB1` `EX_ENUM` alias preservation (`f1475bc`)**: snapshotted and restored module-qualified `EX_ENUM` nodes (`alias::fn(...)`, `alias::CONST`, `alias::Class(...)`) before `ZXB1` emission so precompiled packages like `zx-crypto` never degenerate into self-recursive calls.
- **WASM vtable/super/Result `main`/target-pruning & `E0401` attribution (`4971134`, `8eb4c8a`, `f1475bc`)**: fixed `g_ints[c.vtable_start + vi]`, `super(...)` constructor chaining, `Result` `main` `_start`, `-O1..-O3` target pruning, `E0401` module attribution, and RFC 5737 `192.0.2.0/24` doc CIDR in `std/net/net.zx`.
- **Cross-module semantic error file attribution**: synced `diag_set_mod` with `g_cur_mod` and restored `g_cur_mod` in `resolve_iface_by_id`.
- **32-bit OS struct layouts & Thumb-2 `rwa_udivmod64` carry**: aligned `WSAPOLLFD`, `PROCESSENTRY32W`, `SYSTEM_INFO`, 32-bit `timespec`, `Elf32_auxv_t`, and ARM32/ARM64 `epoll_event`; fixed `t2_adcs_rr`.
- **Win64/Linux x64 runtime & packaging fixes**: restored Win64 runtime epilogues, ABI v2 `dir_open`, stack frames, `str_concat_rt`, 16-byte Linux x64 heap alignment, and `mod.zm` staging across packaging scripts.

## [0.6.0] - 2026-12-27

## [0.6.0] - 2026-12-27

### Added
- **Unrestricted MSVC-style inline assembly blocks (`@asm("x64"|"arm64") { ... }`)** (`lib/zynx_syntax/lexer.zx`, `compiler_zx/ast.zx`, `compiler_zx/parser.zx`, `compiler_zx/inline_asm_scan.zx`, `compiler_zx/native/inline_asm_{x64,arm64}.zx`, `compiler_zx/native/codegen_{x64,arm64}.zx`, `tools/zxfmt/main.zx`, `tools/zxtest/main.zx`): raw brace-delimited `TK_ASM_BODY` blocks with direct local/param/global/function references, Intel syntax (`x64`) and ARM A64 syntax (`arm64`), mandatory architecture declaration with hard cross-architecture rejection (`E0251`, zero silent skipping), block-local labels/jumps, raw data directives (`.byte`/`.word`/`.dword`/`.qword`/`.inst`/`.align`), zero optimization (functions containing `ST_ASM` skip `opt.zx`, bypass ZIR, and disable leaf-reg/mini-LSRA/peephole), frame-slot callee-saved preservation (excluding `rsp`/`rbp`/`sp`/`x29`/`x30`), no artificial language-level bans (`rsp`/`rbp`/`sp`/`x29`/`x30`, `val`, `async fn`, privileged ops all allowed; checked solely by the assembler validator `E0411`), verbatim `zxfmt` passthrough, and host-gated `tests/asm/` + cross-arch rejection tests (keeping the 43-keyword budget).
- **Mixed C ABI trampoline (`ffi_call_abi` / `ffi_call_abi_f64`) & `@export("c")` callback fixes** (`compiler_zx/native/runtime_{x64,arm64}.zx`, `compiler_zx/native/codegen_{x64,arm64}.zx`, `std/ffi.zx`): up to 16 mixed integer/pointer/`f64` arguments across Win64, SysV AMD64, and AAPCS64 (plus `ffiCallAbi`/`ffiCallAbiF64`/`ffiCallInts` wrappers and null/bounds guards); bare `fn` pointers to `@export("c") pub` functions now resolve to the C ABI wrapper entry (`xg_export_c_label` / `ag_export_c_label`) with callee-saved GPR/FP preservation and stack-argument forwarding; added `tests/cases/038_ffi_call_abi_and_cb.{zx,out}`.
- **In-memory `ZXA1` multi-file `.zp` bundle loader & `src/lib.zx` default entry** (`compiler_zx/native/zp.zx`, `compiler_zx/module.zx`, `tools/zxpkg/main.zx`): deterministic `ZXA1` archive loading with anti-Zip-Slip and symlink rejection, `manifest.zm` `exports[0]` → `src/lib.zx` → first `.zx` entry selection, isolated `g_cur_zp_bundle = -1` during `mod_load_target`, and `<droot>/src/lib.zx` resolution in `mod_resolve_import`.
- **Opt-in `ZIR` block-parameter SSA IR, verifier, optimizer, LSRA, and x86-64 + ARM64 backends** (`compiler_zx/zir.zx`, `compiler_zx/native/codegen_x64.zx`, `compiler_zx/native/codegen_arm64.zx`, `--zir`, `--emit=zir`): flat-pool CFG/SSA representation for scalar functions (`TY_INT`/`TY_BOOL`/`TY_FLOAT`/`TY_VOID`), intra-block `mem2reg` forwarding, constant folding (preserving exit-101 div-by-zero/overflow traps; float literals/ops never folded to preserve NaN/`-0.0`/rounding), algebraic simplification, copy propagation, dead-store/DCE, unreachable-block pruning, target-aware linear-scan register allocation (Win64 6 regs, SysV 4 regs, ARM64 9 regs `X19..X27`), and ABI v1 x86-64 + ARM64 emission (`sumLoop` compiles to `spills=0`; all 35 `tests/cases/*.zx` `.out` tests pass under `--zir -O2`; added `tests/cases/037_zir_float.{zx,out}`).
- **Contextual stackless `async`/`await` & `std/async::Reactor`** (`compiler_zx/async_lower.zx`, `compiler_zx/ast.zx`, `compiler_zx/parser.zx`, `std/async.zx`): contextual `async fn` and postfix `.await` (keeping the 43-keyword budget), lowering into `<name>__Future` state structs, `<name>__zero()`, constructor wrappers, and `<name>__poll(*<name>__Future, *Waker) => Poll<R>`; supports `void` `async fn`, top-level LIFO `defer` across `.await` points and early returns, and `.await` inside `if`/`else if`/`else`/`while`/`loop` (with `break`/`continue`); added `Poll<T>`, `Waker`, `YieldOnce`/`yieldOnce`, and `std/poll`-backed RAII `Reactor`; emits `E0250` for unsupported positions (`async fn main`, generic `async fn`, binding/returning void async calls, nested `defer`, `.await` outside `async fn`); added `tests/cases/035_async_await_and_reactor.{zx,out}`, `tests/cases/036_async_advanced.{zx,out}`, and `tests/invalid/{async_main,await_outside_async}.{zx,err}`.

### Changed
- **Standard library extraction & deprecated API cleanup (synchronized with sibling `Zynx-Packages`)**: removed `std/crypto.zx` (now `zx-crypto`), `Complex`/`complex*`/`Matrix` from `std/math.zx` (now `zx-matrix`), and `HttpRequestLine`/`parseHttpRequestLine` from `std/net.zx` (now `zx-http`); removed `tests/cases/019_crypto.{zx,out}`; removed superseded non-generic/deprecated helpers (`IntList`/`StrIntMap` in `std/collections`, `OptionInt`/`ResultInt`/`ResultStr` in `std/result`, `IntChannel`/`chan_*` in `std/async`, `lastDlError()` in `std/ffi`) and migrated differential tests (`std/` now 29 `.zx` modules / 8,022 lines; `bootstrap/bootstrap.lock` `std_hash` updated).
- **Compiler dead-code & legacy script cleanup**: removed unused helpers/tables across `compiler_zx/` (`zp_read_source`, `xg_sym_of`, `xg_binop_int`, `add_printf_plan`, `sb_push_ln`, `sb_push_indent`, `xlt_byte_size`, `xm_read_u32`, etc.), `lib/zynx_binfmt/dwarf_reader.zx` (`dc_rem`), and `tools/zxfmt/main.zx` (`fb_as_str`, `fb_free`, `is_type_kw`); deleted retired C99-era `scripts/bootstrap.{sh,ps1}`.
- **Upgraded `W0205` to default error `E0248`** (`compiler_zx/sema.zx`): copying or capturing a type with a `~Class()` destructor without `@allow("copy")` now fails by default (matching `--strict`). Updated `tools/zxtest/main.zx` to verify default `E0248`, `--strict E0248`, and `@allow("copy")`.
- Synced repository documentation (`Agent.md`, `README.md`, `README.en.md`, `bootstrap/README.md`, `docs/{design,grammar,module-loader,runtime-semantics,stdlib,adr-abi-v1,adr-async-await,adr-generic-types,adr-zir-optimizer,roadmap-v07-migration}.md`, `.agents/docs/ecosystem-roadmap.md`) and `bootstrap/bootstrap.lock` `std_hash`.

### Fixed
- Fixed ARM64 `mrs`/`msr` system register encoding in `compiler_zx/native/inline_asm_arm64.zx` (`0x3FFF` → `0x7FFF` mask), preserving bit 14 (`op0`) so `mrs x0, cntvct_el0` encodes `0xD53BE040` instead of illegal `0xD533E040` on Apple Silicon.
- Skipped `.git`, `target`, `tests/invalid`, and `differential/invalid` subdirectories when `zxdoc --check-markers` recurses through a directory tree (matching `zxtest` `[1/5]`), fixing `zxdoc --check-markers .` exit code `1` on intentional negative lex fixtures.
- Preserved `g_item_is_async` in `compiler_zx/module.zx` when re-adding module items in dependency postorder (preventing `async fn` flags from being dropped across module loading).

## [0.6.0-beta.1] - 2026-12-25

### Added
- **Pure-Zynx binary format verifier** (`lib/zynx_binfmt/verify.zx`): zero-Python, zero-`compiler_zx/`-dependency verifier (embedded FIPS 180-4 SHA-256) covering ELF64, PE32+ (incl. ASLR/`.reloc`/imports/exports), COFF64, Mach-O 64 (incl. page-level SHA-256 `LC_CODE_SIGNATURE`), static archives, `ZPX1` `.zp`, and `ZXA1` (anti-Zip-Slip, symlink/non-regular mode rejection, no trailing bytes, full `CHECKSUMS` validation). Wired into `zxtest --binfmt-verify`, standalone `zxtest --verify-binfmt`, and both `scripts/bootstrap_selfhosted.{sh,ps1}` (with temporary `zxpkg pack` `.zp` smoke gate). `scripts/verify_binfmt.py` remains only as an optional external CI cross-check script.
- **Module-qualified type annotations & `.zp` `@dep`/`@bind` lookup**: added `alias::Type` / `alias::Type<T...>` resolution in `parser.zx` / `sema.zx` (with `std::Type` rejected as `E0200`), `.zp` resolution for `@dep` / `@bind` in `module.zx`, and tests `tests/cases/034_qualified_types.*` and `tests/invalid/{ambiguous_type,std_dir_type_qualifier}.*`.
- **Optimizer coverage & regression suite**: extended `compiler_zx/opt.zx` to fixed-width integers (`i8`/`u8`/`i16`/`u16`/`i32`/`u32`/`u64`/`int`, conservatively skipping high-bit signed-sensitive `TY_U64` ops and preserving exit-101 traps), verbatim `EX_FLOAT` literal propagation (zero rounding drift, no float algebraic simplification), and up to 2 incremental wrapper-chain inline rediscovery rounds; added `tests/cases/033_opt_fixed_width_and_inlining.{zx,out}`.

### Changed
- **AST optimizer compile-time speedups** (`compiler_zx/opt.zx`): replaced linear-scan `opt_cp_*` lookups with O(1) epoch-stamped `sym_id` tables, cached per-function `goto`/`defer` flags, switched `-O2`/`-O3` finalization to pure DCE, and completed `opt_dce_block` recursion into loop/`defer` sub-expressions (Windows x64 3x median `opt` time: `-O2` `539.6 -> 410.7 ms` / `-23.9%`, `-O3` `1,377.4 -> 1,050.2 ms` / `-23.8%`; baseline recorded in `docs/performance.md`).
- **Exit-code-3 write diagnostics** (`compiler_zx/main.zx`): unified all write-failure messages to `error: failed to write <kind> '<path>'` (header, profile trace, executable/object/static/shared/package, and `run` temp executable).

### Fixed
- Added `ZXA1` archive and `CHECKSUMS` validation (anti-Zip-Slip, symlink rejection, trailing bytes, duplicate paths) to `scripts/verify_binfmt.py`.

## [0.6.0-alpha.3] - 2026-12-24

### Added
- **Four-tier optimization levels `-O0` / `-O1` / `-O2` (`-O`) / `-O3`** (default remains `-O0`; `-g` forces `-O0`; libraries keep all `pub` symbols):
  - `-O1`: single-pass AST folding/simplification/short-circuit/terminator truncation, asm peepholes, and compare-branch fusion.
  - `-O` / `-O2`: 2-pass folding, refcount DCE, executable-only unreachable function pruning, extended `for`/simple `if`/direct scalar call mini-LSRA, and pure `TY_INT` leaf-function regalloc.
  - `-O3`: adds safe single-expression pure scalar leaf-function inlining (`<= 4` params, `<= 16` nodes, `4096`-node clone budget, excluding `/` and `%`), immutable local scalar constant propagation (strict unary whitelist incl. `UN_POST_INC`/`UN_POST_DEC`), and up to 6 fixed-point iterations before DCE and pruning.
  - Added `tests/cases/032_opt_levels.{zx,out}` covering cascading const-prop, leaf inlining, and mutation/address-taken/`++`/`--`/destructuring guards.

## [0.6.0-alpha.2] - 2026-12-24

### Added
- **Opt-in `-O` / `-O1` optimization pipeline** (permanently default OFF as `-O0`; `-g` / `--debug` auto-downgrades to `-O0`):
  - `compiler_zx/opt.zx`: constant folding (preserving exit-101 runtime traps for div/mod-by-zero and `INT_MIN / -1`), algebraic simplification (`x / 2^n -> x >> n` strictly restricted to `TY_U8`), boolean short-circuiting, constant `if`/`while` simplification, dead-code truncation after terminators (skipping blocks with `defer`/`goto`), pure unused local/expression elimination, and executable-only unreachable function pruning (`g_fn_live`, keeping all `pub` symbols in libraries).
  - Peephole optimizations in `x64_asm.zx` / `arm64_asm.zx` (redundant `mov`/`fmov`/`add 0`/fallthrough jump/adjacent stack `store; load` elimination, shortest x64 `imm8` encodings for `add`/`and`/`cmp`) and direct integer compare-branch fusion in `codegen_x64.zx` / `codegen_arm64.zx`.
  - `tests/cases/031_opt_pipeline.{zx,out}`, `zxtest --opt --binfmt-verify`, `-O` 3-stage self-compile fixed point & cross-target binary matrix checks in `verify-and-package.yml`.
- **Zero-dependency binary format verifier** (`scripts/verify_binfmt.py`): validates ELF64, PE32+, COFF64 `.obj`, Mach-O 64 ARM64 (including page-level SHA-256 recomputation of `LC_CODE_SIGNATURE`), static archives, and `.zp` (`ZPX1`); wired into `bootstrap_selfhosted.sh`, `zxtest --binfmt-verify`, and CI.

### Changed
- **PE32+ ASLR & ELF64 `PT_GNU_STACK` hardening**: PE `.exe`/`.dll` expand headers to `0x400`, emit `.reloc` section, and enable `DYNAMIC_BASE | HIGH_ENTROPY_VA` (`0x8160`); ELF `.exe`/`.so` bump `XELF_TEXT_FILE_OFF` to `0x200` and add non-executable `PT_GNU_STACK` (`RW`); `dynlib.zx` copies non-empty `xa_data`.
- **Extended register allocation (x64 & ARM64)**: expanded ARM64 mini-LSRA GPR pool from 5 (`X19`–`X23`) to 10 (`X19`–`X28`), added `ST_FOR_C`, simple scalar `if`/`else`, non-variadic direct scalar calls, and pure `TY_INT` leaf-function regalloc on both backends (`matmul_1024` `--unchecked` on macOS ARM64 improved from `3,674 ms` to `199 ms`).
- **READMEs rewritten** (`README.md`, `README.en.md`) to lead with problem statement, C/Rust/Go/Zynx trade-offs, and accurate Windows `kernel32.dll`/UTF-8 and Linux static ELF64 `std/ffi`/`std/net` boundaries.

### Fixed
- Avoided macOS `TIME_WAIT` port collisions when running `zxtest --opt` back-to-back by adding port fallback loops in `tests/cases/013_phase_de_ffi_net.zx` and `tests/cases/023_time_net_entropy.zx` (keeping `std/net.zx` unchanged).

## [0.6.0-alpha.1] - 2026-12-23

### Added
- **Resource safety (M1)**: Move-only destructor copy warning `W0205` (upgraded to `E0248` under `--strict`), `@allow("copy")`, atomic RC + per-lambda `drop_fn` stubs for `Fn` closures (ABI v1 16B layout preserved), `dropInPlace<T>(*T)` intrinsic, recursive `Rc<T>`/`Arc<T>` destructors with `Weak<T>`/`ArcWeak<T>`, element drops in `Vec`/`Deque`/`RingBuf`/`HashMap` + `Arena::registerDrop`, and Windows spinlock-cached `env_get` / Linux zero-alloc `envp` + `env_get_owned`.
- **Generics & concurrency (M2)**: Generic `Channel<T>`, contextual `where T: Bound` constraints (`Eq`, `Ord`, `Copy`, declared `interface`, error `E0249`, still 43 keywords), and [docs/adr-async-await.md](docs/adr-async-await.md) / [docs/adr-generic-constraints.md](docs/adr-generic-constraints.md).
- **Async I/O & FFI thread-safety (M3)**: `std/poll` prototype (`epoll` / `IOCP` / `kqueue`) + `benchmarks/poll_echo.zx` (10,000 IOCP events in ~56 ms on Windows x64), and mutex-serialized `openLibResult` / `loadSymResult` returning owned `Err(str)` (`dl_error` / `lastDlError` marked deprecated).
- **Offline `.zp` tooling & ARM64 mini-LSRA (M4)**: Repositioned `zxpkg` as an offline, deterministic `lib`-only `.zp` package tool (`pack`, `import <file.zp> [--sha256 <hex>]`, `verify`, `list`; zero network features) using `ZPX1` + `ZXA1` (`mode=0o644`, `mtime=0`, LF normalization, anti-Zip-Slip, symlink rejection, `CHECKSUMS`, atomic extract/rename/rollback), TOML `ZYNXLOCK2` (`lock_version = 2` + `[[package]]`, backwards-compatible with legacy line-style `ZYNXLOCK1`/`ZYNXLOCK2`) and TOML `.zm` manifest parsing + `src/lib.zx` `@dep` fallback, ARM64 mini-LSRA (`ag_try_emit_reg_loop` using `X19..X23` and `D8..D15`), [docs/adr-zir-optimizer.md](docs/adr-zir-optimizer.md), and [docs/roadmap-v07-migration.md](docs/roadmap-v07-migration.md) (v0.7 extraction blueprint; deprecated stdlib items remain intact in v0.6).

### Changed
- **`zxpkg` re-included in default installers & release archives**: With `zxpkg` repositioned as an offline local `.zp` library tool (no official package server required), Windows NSIS, macOS `.pkg`, Linux `.deb`/`.rpm`, and CI packaging checks now ship all 7 tools (`zynxc`, `zxtest`, `zxfmt`, `zxdoc`, `zxdb`, `zxprof`, `zxpkg`).

### Fixed
- Fixed `E0402` when running `zynxc build --emit=zp` / `zxpkg pack` on modules importing `std/*` (including `std/console`) by treating all `std/*` modules as toolchain-implicit dependencies without bundling their runtime code into `.zp`.
- Fixed `DEF_BLOCK` vs `DEF_BLK_ID` arena collision in `sema.zx` / `codegen_*.zx` so destructors execute cleanly across `if`/`while`/`loop`/`for`/`for-range` blocks.
- Fixed Windows `xrt_env_get` stack frame overwrite (`WideCharToMultiByte` stack slot) and use-after-free bugs in `tools/zxpkg/main.zx` `cmd_import` / `cmd_verify`.
- Fixed infinite loop (`while pos <= ltext.len`) and post-free read of `cur_path` when verifying TOML `ZYNXLOCK2` in `compiler_zx/module.zx`.

## [0.5.0] - 2026-12-23

### Added
- **Dependency gating & resolution binding**: Function-level `@dep("pkg")` (repeatable hard dependency gate) and `@bind("pkg")` (max one; soft or hard priority binding, with `@bind("local")` suppressing `W0203`), diagnostics `E0246` (unavailable function/`main`), `E0247` (`@bind` overload mismatch without fallback), and `W0203` (unannotated local shadows direct import).
- **`ZYNXLOCK2` SHA-256 dep locking**: `zxpkg lock` writes real SHA-256 `dep:<alias>=<sha256>` entries reusing `compiler_zx/native/sha256.zx`; `zynxc` adds warning-emitting `--no-dep-lock` escape hatch for development only.
- **Literals**: Binary (`0b`/`0B`), octal (`0o`/`0O`), single-byte ASCII character literals (`'a'`, default `u8` with integer-context inference; empty/multi-byte/non-ASCII rejected with `E0004`), and direct `-9223372036854775808` (`INT_MIN`; bare `9223372036854775808` allowed only as `u64`).
- **Runtime diagnostics**: `dl_error()` / `lastDlError()` / `openLibResult()` / `loadSymResult()` (process-global static slot, explicitly non-thread-safe), located `panic` (`panic: <reason> at <rel-file>:<line>`, deterministic relative paths, exit code `101`), and `ZYNX_BACKTRACE=1`/`full` hex frame-pointer backtrace.
- **Stdlib & tooling**: `Rc::tryGet()` / `Arc::tryGet()` non-destructive `Option` wrappers; `zxfmt` multi-path and `--recursive`/`-r`; `--strict` unwrap warning `W0204` with function-level `@allow("unwrap")`.
- **Governance & CI**: Added [TRADEMARK.md](TRADEMARK.md) and [CHANGELOG.md](CHANGELOG.md); expanded CI workflows with explicit smoke tests for all 7 tools (`zynxc`, `zxtest`, `zxfmt`, `zxdoc`, `zxdb`, `zxprof`, `zxpkg`).

### Changed
- **`zxpkg` omitted from default user installs**: While no official package server exists, installers (Windows NSIS, macOS `.pkg`, Linux `.deb`/`.rpm`) and default portable archives ship the 6 core tools (`zynxc`, `zxtest`, `zxfmt`, `zxdoc`, `zxdb`, `zxprof`). `zxpkg` remains built from source (`tools/zxpkg/zxpkg.zm`) and tested in CI for local `ZYNXLOCK2` and `.zp` workflows. Uninstalling still removes legacy `zxpkg` binaries/wrappers from older releases.
- `zxpkg verify` reports `verified N artifact(s)` when no `dep:` entries are present and `verified N artifact(s), M dep(s)` when `dep:` entries are checked.
- `zxtest` `[1/5]` lex/parse sweep now skips `tests/invalid/` directories so intentional lex/parse negative contracts are validated solely in `[3/5]`.

### Fixed
- Fixed x64 IEEE-754 `ucomisd` `NaN` comparisons (`==`, `!=`, `<`, `<=`) in `compiler_zx/native/codegen_x64.zx` and added `XCC_P`/`XCC_NP`/`xin_setcc_reg` in `x64_asm.zx`, resolving `tests/cases/022_string_utils.zx` exit `19`.
- Hardened Windows NSIS installer (`packaging/windows/zynx.nsi` & `update_env.ps1`): strip trailing slashes on `$INSTDIR` and uninstall registry comparisons, remove unsafe `AllUsers` uninstall fallback, relaunch uninstaller via `"$EXEPATH"`, add `SetErrorLevel 0` after `runas` relaunch, drop redundant `$AddToPath`/`$SetStdDir` resets, log `update_env.ps1` failures via `DetailPrint`, write decimal KB `EstimatedSize`, use `Delete "$INSTDIR\std\*"` to match installation, and preserve trailing semicolons / registry value kind / empty segments when adding and removing `PATH` entries.

### Known Issues
- `zynxc build --emit=zp` / `zxpkg pack` currently hits `E0402` on files pulling in `std/console` (e.g., `tests/hello.zx`); pure library modules pack cleanly.
- Linux x64 and macOS ARM64 `dl_error` / `panic_loc` runtime stubs were determinism-checked on Windows only in this pass and await native CI execution.

## [0.4.0] - 2026-12-23

### Added
- **Module import aliases & qualified names** (`c4ba934`): `import "path" as alias;`, `alias::fn` / `alias::fn<T>` / `alias::GLOBAL` / `alias::Class`, `(module_id, name)` sema symbol tables, and cross-module unqualified collision errors (`E0206`).
- **`try { ... }` block expressions** (`84f1d25`): Full AST/Parser/Sema/x64/ARM64 support for `EX_TRY_BLOCK`, scoping `defer`/destructors inside the block on `try` short-circuit.
- **Standard library Phase 2 & `std/entropy` split** (`ea48f37`): Added `std/entropy.zx`, FDLIBM transcendental functions in `std/math`, string helpers in `std/string`, monotonic clock/RFC3339 in `std/time`, socket timeout/non-blocking/poll and L2 primitives in `std/net`, `Vec::asSlice()`, and unified `linux_syscall6`.
- **Ecosystem planning docs** (`d9cb668`): Added roadmap and `zx-matrix` design drafts.

### Changed
- Marked `std/crypto`, `std/net` `HttpRequestLine`, and `std/math` `Complex`/`Matrix` deprecated (v0.6), planned for extraction into separate packages in v0.7.

## [0.3.0] - 2026-12-22

### Added
- Pure-Zynx `std/crypto` (Tier 1) and `std/rand` with OS device entropy (`36c08a3`).
- Verified `v0` `Zynx-Seed` emergency compatibility bridge and refreshed `std_hash` (`5c06149`).

## [0.2.3] - 2026-12-22

### Added
- Dual licensing under `MIT OR Apache-2.0` with SPDX header and compiler output clarification (`87d7ebe`).
- Native installers for Windows (NSIS), macOS (`.pkg`), and Linux (`.deb` / `.rpm`) with updated CI and release workflows (`f84fb19`).

### Fixed
- Resolved doc/script drift, Linux `mmap` OOM, branch `delete` checking, and `W0202` (`a747026`).

## [0.2.2] - 2026-12-21

### Added
- Unified `printf` compile-time format checking and `W0XXX` warning scheme (`b8f8208`).
- `zxdoc` `/** ... */` block comments, `md`/`txt`/`html` export, `--all`, `--symbol`, and English-only exported headings (`0ed2fc8`, `8e8f2fa`, `a7bded1`).
- Versioning, release, and seed-compat skills, `docs/release.md`, and `v0` `Zynx-Seed` compatibility bridge (`69d0297`, `7d61e63`).

### Changed
- Rotated pinned `stage0` trust anchor to `0.2.2` (`4673dae`, `e48e999`).

## [0.2.1] - 2026-12-21

### Added
- Native Linux `linux_syscall6` socket backend for `std/net` (`d9de57c`).
- x64 mini-LSRA loop promotion, SIB/SSE2 emission, and blocked `mulInto` optimizations (`4d38fdb`).

### Fixed
- Added `CLONE_SYSVSEM` to Linux `clone` flags (`52dc0d0`).

## [0.2.0] - 2026-12-21

### Added
- Phase A–G stdlib facades, fixed-width numeric types, `@repr(C)`, syntax sugar, conservative `delete` checks, `std/ffi`, and TCP/UDP `std/net` (`c517716`, `389f254`, `4e31ac5`).
- `zxfmt`, `zxdoc` MVP, and `zxtest` std doctests (`c8b1ec1`).
- `matmul_1024` and `tcp_echo` benchmarks (`e96b145`).
