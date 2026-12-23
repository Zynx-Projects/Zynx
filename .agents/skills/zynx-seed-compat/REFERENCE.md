# Zynx-Seed Compatibility Reference

Companion reference for [SKILL.md](SKILL.md). Policy SSOT: [docs/release.md](../../../docs/release.md) §3.

## Archived Seed Provenance

- Repository: `Zynx-Seed` (`https://github.com/Zynx-Projects/Seed.git`)
- Frozen commit: `source_commit = 77e879d6ebcd53347ad10c2ceb7338aed5ed1623` (archive HEAD `03c1d25`)
- Note: `Zynx-Seed` predates the `0.x` renumbering, so `Zynx-Seed/std/std.zm` declares `version "1.0.0"`.

## Known `Zynx-Seed` Limitations

| Area | Symptom | Avoidance in `bootstrap/seed-compat/v<MAJOR>/` |
| --- | --- | --- |
| `*T <-> int` casts | 7 `error[E0209]` errors in `std/mem.zx` (`allocBytesAligned` / `freeAligned`) | Use minimal `std_min/` copied from seed-compatible `std/` (`console`, `fs`, `mem`, `os`, `time` + `std.zm`). |
| Deep `\|\|` chains inside `compiler_zx` | `Zynx-Seed`-built `b_stage1.exe` crashes with `-1073741819` (`0xC0000005`) at 14 chained `\|\|` terms inside `sema_is_c_fmt_conv` (`13` exits `0`, `14` faults) | Split long boolean chains into short `if ... { return true; }` statements; always run `bridge_stage1 -> bridge_stage2` on the bridge snapshot before building current `compiler_zx/`. |
| Post-seed syntax/features | Syntax added after `77e879d` is rejected by `zynxc-seed` | Keep each `v<MAJOR>/` snapshot strictly within the `Zynx-Seed` subset, separate from daily `compiler_zx/`. |
| Windows PE stack defaults | `Zynx-Seed`-emitted `b_stage1.exe` uses `SizeOfStackReserve = 0x200000`, `Commit = 0x100000` | Avoid deepening expression nesting in seed-compiled bridge code; never assume `b_stage1` can compile unmodified main `compiler_zx/`. |

## Major Version Matrix

| Major Line | Bridge Path | Base Version | Status (2026-12-22) | Verified Targets |
| --- | --- | --- | --- | --- |
| `0.y.z` | [`bootstrap/seed-compat/v0/`](../../../bootstrap/seed-compat/v0/README.md) | `0.2.2` | **Verified** (`0.2.2` `stage3 == stage4`; `0.3.0` `stage4 == stage5 == canon`; `0.5.0` `stage4 == stage5 == canon_s2`) | Windows x64 native chain + cross-emitted `linux-x64` / `macos-arm64` SHA-256 matched (Linux/macOS native host runs pending CI) |

## Cutting a New `v<MAJOR>/` Bridge

1. Copy the last `Zynx-Seed`-buildable compiler snapshot into `bootstrap/seed-compat/v<MAJOR>/compiler_zx/` plus `lib/zynx_syntax/lexer.zx` and minimal `std_min/`.
2. Remember: if `compiler_zx/` has drifted past `Zynx-Seed`, fork from the previous `v<MAJOR-1>/` bridge instead of main `compiler_zx/`, adding only the minimal support needed to compile the new major compiler (`v(N-1) -> vN`).
3. Verify the full 3-step chain:
   - `Zynx-Seed -> bridge_stage1` (using `v<MAJOR>/std_min`)
   - `bridge_stage1 -> bridge_stage2` (using `v<MAJOR>/std_min`)
   - `bridge_stage2 -> stage3 == stage4` (current `compiler_zx/zynx.zm` using `./std`)
4. Record exact commands, exit codes, host OS, and SHA-256 hashes in `bootstrap/seed-compat/v<MAJOR>/README.md`. Never mark Linux/macOS native chains verified unless executed on those hosts.
5. Delete any scratch directories under `target/_*` after verification.
