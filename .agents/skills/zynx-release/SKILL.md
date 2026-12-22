---
name: zynx-release
description: Manage Zynx 5-stage releases (Nightly, Alpha, Beta, RC, Release), freeze rules, cross-platform packaging, lock verification, and orphan release branches. Use when cutting a release, choosing a release stage, enforcing Feature/Code Freeze, tagging, or creating a history-free release branch.
---

# Zynx Release Workflow

Authoritative lifecycle table and rules live in [docs/release.md](../../../docs/release.md) §2. Always validate version numbers with the `zynx-versioning` skill first.

## 5-Stage Gates

| Stage | Format | Freeze / Gate |
| --- | --- | --- |
| Nightly | `X.Y.Z-nightly.YYYYMMDD` (UTC) | No freeze; preview builds allowed without `stage0` rotation |
| Alpha | `X.Y.Z-alpha.N` | No freeze; `--skip-stage0-hash` allowed for local dev |
| Beta | `X.Y.Z-beta.N` | **Feature Freeze**: bug fixes and perf only; reject new features |
| RC | `X.Y.Z-rc.N` | **Code Freeze**: blocker/security fixes only; **require** 3-OS lock + `std_hash` + tag `vX.Y.Z-rc.N` |
| Release | `X.Y.Z` | Identical code to last verified RC (version bump only); **require** 3-OS lock + `zxtest --fixed-point` + `SHA256SUMS.txt` + tag `vX.Y.Z` |

## Release Checklist

1. Confirm stage and version via `check_version.{ps1,sh}` (`-Proposed`, `-Change`, `-Stage`).
2. Verify Feature Freeze (`beta`) or Code Freeze (`rc` / `release`).
3. Run self-hosted 3-stage bootstrap (`scripts/bootstrap_selfhosted.{ps1,sh}`) and `zxtest --fixed-point`.
   - For `rc` / `release`: do **not** pass `--skip-stage0-hash`; verify `windows-x64`, `linux-x64`, `macos-arm64`, and `std_hash` against `bootstrap/bootstrap.lock`.
4. Build all 7 tools for all 3 targets, package OS + per-tool archives with `0755` POSIX bits on ELF/Mach-O, and generate `SHA256SUMS.txt`.
5. Tag `v<version>` (annotated tag) and push; if publishing a history-free branch, use an orphan branch (never rewrite `main`). See [REFERENCE.md](REFERENCE.md).
