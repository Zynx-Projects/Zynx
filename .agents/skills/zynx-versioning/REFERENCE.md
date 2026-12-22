# Zynx Versioning Reference

Companion reference for `zynx-versioning`. Canonical policy: [docs/release.md](../../../docs/release.md).

## SemVer 2.0.0 Quick Rules

- Format: `MAJOR.MINOR.PATCH[-PRERELEASE][+BUILD]`
- No leading `v` inside source/manifest files (use `v` only on Git tags).
- No leading zeroes in numeric identifiers (`0.2.01`, `1.0.0-alpha.01` are invalid).
- Pre-release identifiers allow only `[0-9A-Za-z-]` separated by `.`.
- Build metadata (`+...`) is ignored for precedence comparison.

## `0.y.z` vs `>= 1.0.0` (SemVer §4)

| Change Type | `0.y.z` | `>= 1.0.0` |
| --- | --- | --- |
| Breaking syntax/API/ABI/error-code/ZPX1 change | `MINOR` | `MAJOR` |
| Backward-compatible feature, API, CLI flag, or target | `MINOR` | `MINOR` |
| Backward-compatible bug fix, perf, or diagnostic tweak | `PATCH` | `PATCH` |
| Docs/comments/tests/internal refactor only | No bump | No bump |

## Precedence Examples (SemVer §11)

`1.2.0-alpha.1 < 1.2.0-beta.1 < 1.2.0-nightly.20261222 < 1.2.0-rc.1 < 1.2.0-rc.2 < 1.2.0`

- Note: ASCII ordering places `nightly` between `beta` and `rc` when sharing the same `X.Y.Z` core version! Use `nightly` on the next unreleased `X.Y.Z` target line.
- A pre-release always sorts **lower** than its matching release (`0.2.2-alpha.1 < 0.2.2`).

## Files Checked by `check_version.{ps1,sh}`

- Manifests (9): `compiler_zx/zynx.zm`, `lib/zynx_syntax/zynx_syntax.zm`, `std/std.zm`, `tools/{zxdb,zxdoc,zxfmt,zxpkg,zxprof,zxtest}/*.zm`
- Source strings (8): `compiler_zx/main.zx`, `compiler_zx/native/dwarf.zx`, `tools/{zxdb,zxdoc,zxfmt,zxpkg,zxprof,zxtest}/main.zx`
