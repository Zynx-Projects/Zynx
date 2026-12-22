# Zynx `v0` Seed Emergency Compatibility Bridge

Pure-Zynx emergency bootstrap bridge for the `0.y.z` major line. It lets the archived `Zynx-Seed` compiler rebuild the current self-hosted `compiler_zx/` without relying on `bootstrap/stage0/` and without reintroducing Rust or C into this repository.

## Baseline & Provenance

- **Seed repository**: `Zynx-Seed` (`source_commit = 77e879d6ebcd53347ad10c2ceb7338aed5ed1623`, repo HEAD `03c1d25`).
- **Snapshot base**: `Zynx v0.2.2` (`compiler_zx/`, `lib/zynx_syntax/lexer.zx`, plus minimal 5-module `std_min/` copied from `Zynx-Seed/std/`).
- **Minimal contents**:
  - `compiler_zx/` — copy of `v0.2.2` compiler with a single compatibility rewrite in `compiler_zx/sema.zx` (`sema_is_c_fmt_conv`).
  - `lib/zynx_syntax/lexer.zx` — shared lexer imported via `../lib/zynx_syntax/lexer`.
  - `std_min/` — minimal 5-module seed-compatible standard library (`std.zm`, `console.zx`, `fs.zx`, `mem.zx`, `os.zx`, `time.zx`).

## Diagnosed `Zynx-Seed` Incompatibilities (2026-12-22)

1. **`std/mem.zx` pointer-integer casts (`error[E0209]`)**:
   - Compiling `compiler_zx/zynx.zm` with `./std` fails under `zynxc-seed.exe` with 7 `E0209` errors in `std/mem.zx` lines 120–125 and 136–137 (`allocBytesAligned` / `freeAligned` cast `*u8 <-> int` and `int <-> *int`).
   - Workaround: build `bridge_stage1` and `bridge_stage2` using `--std-dir bootstrap/seed-compat/v0/std_min` (only the 5 modules `compiler_zx` imports; `compiler_zx` does not call `allocBytesAligned`/`freeAligned`).
2. **`sema_is_c_fmt_conv` 14-term `||` chain (`0xC0000005`)**:
   - A `zynxc-seed`-compiled `b_stage1.exe` faults with `-1073741819` (`0xC0000005`) during `sema_analyze` when type-checking the 14-term `||` chain inside `compiler_zx/sema.zx::sema_is_c_fmt_conv` (reproduced via binary search: `13` terms exits `0`, `14` terms crashes with `0xC0000005` on Windows x64). A standalone tiny file containing the same 14-term function compiles and runs with exit `0`, indicating a depth/frame interaction in `Zynx-Seed`'s Windows x64 codegen (`b_stage1.exe` PE has `SizeOfStackReserve = 0x200000`, `Commit = 0x100000`).
   - Workaround: split `sema_is_c_fmt_conv` in `bootstrap/seed-compat/v0/compiler_zx/sema.zx` into 3 short `if ... { return true; }` statements (semantically identical).
   - Because `bridge_stage1` itself was emitted by `Zynx-Seed`, it must compile `v0/compiler_zx/zynx.zm` into `bridge_stage2` first; the self-hosted `bridge_stage2` then compiles unmodified `compiler_zx/zynx.zm` with `./std`.

## Recovery Commands

### Windows (`pwsh`)

```powershell
$seed = "..\Zynx-Seed\target\release\zynxc-seed.exe"
$v0   = "bootstrap\seed-compat\v0"
$out  = "target\_seed_recovery"
New-Item -ItemType Directory -Force $out | Out-Null

# 1. Seed -> bridge_stage1 (from v0 snapshot + std_min)
& $seed build --target windows-x64 --std-dir "$v0\std_min" "$v0\compiler_zx\zynx.zm" -o "$out\bridge_stage1.exe"
# 2. bridge_stage1 -> bridge_stage2 (self-hosted bridge, still from v0 snapshot)
& "$out\bridge_stage1.exe" build --target windows-x64 --std-dir "$v0\std_min" "$v0\compiler_zx\zynx.zm" -o "$out\bridge_stage2.exe"
# 3. bridge_stage2 -> current compiler_zx stage3 and stage4 (using ./std)
& "$out\bridge_stage2.exe" build --target windows-x64 --std-dir .\std compiler_zx\zynx.zm -o "$out\stage3_win.exe"
& "$out\stage3_win.exe"    build --target windows-x64 --std-dir .\std compiler_zx\zynx.zm -o "$out\stage4_win.exe"
```

### Linux / macOS (`bash`)

```bash
SEED="../Zynx-Seed/target/release/zynxc-seed"
V0="bootstrap/seed-compat/v0"
OUT="target/_seed_recovery"
TARGET="linux-x64" # or macos-arm64
mkdir -p "$OUT"

"$SEED" build --target "$TARGET" --std-dir "$V0/std_min" "$V0/compiler_zx/zynx.zm" -o "$OUT/bridge_stage1"
env -i PATH="" "$OUT/bridge_stage1" build --target "$TARGET" --std-dir "$V0/std_min" "$V0/compiler_zx/zynx.zm" -o "$OUT/bridge_stage2"
env -i PATH="" "$OUT/bridge_stage2" build --target "$TARGET" --std-dir ./std compiler_zx/zynx.zm -o "$OUT/stage3"
env -i PATH="" "$OUT/stage3"        build --target "$TARGET" --std-dir ./std compiler_zx/zynx.zm -o "$OUT/stage4"
sha256sum "$OUT/stage3" "$OUT/stage4"
```

## Verified SHA-256 Results (2026-12-22, host: Windows x64, Zynx `v0.2.2`)

All 6 recovery steps exited `0` and matched the canonical `v0.2.2` binaries byte-for-byte:

| Target | Stage / Artifact | SHA-256 |
| --- | --- | --- |
| `windows-x64` | `stage3_win.exe` / `stage4_win.exe` / `target/bootstrap-native/zynxc.exe` | `a0dce65d75d4e57f0d250aa047093d24c92ac808f20f4c3e26f490ff6e42e525` |
| `linux-x64` | `stage4_lin` / `target/release-0.2.2/linux-x64/zynxc` | `610e4606a56cb2226508bab141d6eeb60fc15cecc87762b915db76ba3298429b` |
| `macos-arm64` | `stage4_mac` / `target/release-0.2.2/macos-arm64/zynxc` | `c9bafc24863a33271e0dbb870649ab1cdc951771a757d020fbcf2983c00ab769` |

Note: Native execution of `bridge_stage1` on Linux x64 and macOS ARM64 hosts was not re-run in this check; cross-compiled `stage4` outputs from the recovered Windows compiler matched the `v0.2.2` release artifacts identically.
