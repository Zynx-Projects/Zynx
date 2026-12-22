# Zynx Stage0 Bootstrap Trust Anchor

This directory anchors the Rust-free, self-hosted bootstrap chain for Zynx:

```text
bootstrap/stage0/zynxc-<target>
  -> stage1/zynxc_1
  -> stage2/zynxc_2
  -> stage3/zynxc_3        verified: sha256(zynxc_2) == sha256(zynxc_3)
  -> target/bootstrap-native/zynxc (+ zxtest / zxfmt / zxdoc / zxdb / zxprof / zxpkg)
```

## Files

- `bootstrap.lock`: pinned `stage0_version`, `source_commit`, expected SHA-256 for all three native targets (`macos-arm64`, `linux-x64`, `windows-x64`), and `std_hash` (a sorted SHA-256 manifest over the repository's `std/*.zx` and `std/std.zm`).
- `stage0/` (gitignored): local pinned `stage0` binaries, `zynxc-macos-arm64`, `zynxc-linux-x64`, and `zynxc-windows-x64.exe`. They are not committed; the checksums in `bootstrap.lock` are the anchor.

**Fresh checkout:** because these binaries are not committed, obtain `stage0-zynxc-<target>` from the release artifacts and place it at `bootstrap/stage0/zynxc-<target>` (`.exe` for `windows-x64`), or pass `--stage0 <path>` / set `ZYNX_STAGE0=<path>`. The bootstrap script verifies the binary against `bootstrap.lock`; it cannot build from a cold checkout without a pinned stage0.

## `std_hash` Enforcement & Trust Boundary

1. **Enforced in bootstrap & CI (`scripts/bootstrap_selfhosted.sh`)**: By default, the script verifies **both** the `stage0` binary SHA-256 and `std_hash` of the repository `std/` tree against `bootstrap.lock`, then runs every compiler stage with `PATH=""` and `--std-dir "$REPO_ROOT/std"`. `--skip-stage0-hash` skips both checks for local `std/` development only.
2. **Caller-controlled overrides in direct `zynxc` CLI usage**: the `zynxc` binary does not embed `std_hash`. When a developer explicitly passes `--std-dir <dir>`, sets `ZYNX_STD_DIR`, or configures `std "<dir>";` in `zynx.zm`, `zynxc` loads that caller-selected `std/` without checking `bootstrap.lock`. `std_hash` closes the trust chain for reproducible bootstrap builds and the official source tree; explicit overrides are the caller's responsibility.
3. **No source-ancestor search**: `compiler_zx/module.zx` does not walk parent directories of the input `.zx` source file, which would allow a `std/` in an untrusted directory to hijack compilation. The exact five-level lookup order (including up to four parent directories of the executable) is defined only in [docs/module-loader.md](../docs/module-loader.md).
4. **Diverse Double-Compilation (DDC)**: if the archived Rust seed repository is checked out next to this repo, `ZYNX_SEED_DIR=../Zynx-Seed bash scripts/ddc_check.sh` recompiles `compiler_zx/` through both the pinned `stage0` chain and the archived seed chain and compares the resulting stage2 hashes. DDC is optional and is not part of the default bootstrap script. It only applies while `compiler_zx/` stays within the seed's language subset.

## Current Stage0 Provenance (0.2.1)

Values below are copied from `bootstrap.lock`; if they differ, the lock file and the release commit are authoritative.

- **Source commit**: `8a5de64` (plus `CLONE_SYSVSEM` fix in `compiler_zx/native/runtime_x64.zx`)
- **Built from**: previous `stage0` (`0.1.0`, `macos-arm64`), zero external C compiler (`PATH=""`)
- **Verified artifacts** (pinned in `bootstrap.lock`):
  - `macos-arm64`: SHA-256 `b12298c047fc98ea32bc7dc76d85f793b99b77af84182d6c20e1310c036a8630` (`stage2 == stage3` verified natively on macOS ARM64)
  - `linux-x64`: SHA-256 `1c0324c757003fd5f36bcb82a70e1f4beeecddfc001f6152c1ede9b02d3a8bce` (`stage0 == stage1 == stage2 == stage3` verified under `qemu-x86_64 10.0.13`, plus native Debian 13 VM `60/60 --fixed-point` and cross-reproduced bit-for-bit from Windows x64)
  - `windows-x64`: SHA-256 `9489a63e7241141b0cee8350441f575316068f5c9f42c26799c440469ea9843c` (`stage2 == stage3` verified natively on Windows x64 and cross-compiled on macOS ARM64)
  - `std_hash`: `66789489a5cb7560e4084b510d62bd854c0fd953cf9290b4e4b84d1886ef9501`

Earlier stage0 snapshots and their checksums live in git history; only the current lock values are maintained here.

## Bootstrap Discipline & the `Zynx-Seed` Archive

1. `compiler_zx/` source must remain buildable by the `stage0` pinned in `bootstrap.lock`.
2. A new language syntax may be **implemented** in `compiler_zx/`, but must **not** be used inside `compiler_zx/` itself until a new `stage0` supporting it has been built, fixed-point verified (`stage2 == stage3`), and promoted in `bootstrap.lock`.
3. Normal builds, tests (`zxtest`), formatting (`zxfmt`), and CI use `scripts/bootstrap_selfhosted.{sh,ps1}` with no Rust toolchain required. `scripts/bootstrap_native.{sh,ps1}` are forwarding wrappers for the same flow.
4. The Rust seed compiler (`bootstrap_rs/`) and the legacy C99 runtime were split out to `Zynx-Seed`. This repository is not a Cargo workspace; the old `bootstrap_native.* --with-rust-seed` branches predate the split and are not supported here. Use the archived repository for seed maintenance and `scripts/ddc_check.sh` for a differential check.
5. `bash scripts/export_seed_repo.sh /tmp/zynx-seed-export` produces a clean export snapshot of the archived seed layout for upstream maintenance.
6. `scripts/bootstrap.sh` and `scripts/bootstrap.ps1` are retired C99-stage scripts retained for history; they are not part of the current build or CI path.
