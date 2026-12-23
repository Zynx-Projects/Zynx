# Changelog

All notable changes to Zynx are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning 2.0.0](https://semver.org/) (see [docs/release.md](docs/release.md)). Git tags use a leading `v` (e.g., `v0.5.0`), while section headings omit `v` to match `.zm` manifests.

## [Unreleased]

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
