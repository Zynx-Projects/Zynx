---
name: zynx-seed-compat
description: Maintain per-major Zynx-Seed emergency bootstrap compatibility bridges and verify seed-to-current rebuild chains. Use when touching Zynx-Seed, ddc_check, bootstrap/seed-compat, major version upgrades, E0209 cast failures, or emergency compiler recovery.
---

# Zynx-Seed Emergency Compatibility

Authoritative policy lives in [docs/release.md](../../../docs/release.md) §3. Detailed seed limitations and matrix live in [REFERENCE.md](REFERENCE.md).

## Core Rule

- Maintain **one pure-Zynx emergency compatibility bridge per `MAJOR` version** under `bootstrap/seed-compat/v<MAJOR>/` (e.g., `v0/`, `v1/`).
- Never reintroduce Rust or C code into the main repo, and never restrict daily `compiler_zx/` features beyond `stage0` discipline.
- Target recovery chain:
  `Zynx-Seed (77e879d) -> bridge_stage1 -> bridge_stage2 -> current_stage3 -> current_stage4 (sha256 stage3 == stage4)`.

## Workflow

1. **On every `MAJOR` bump** (or when `RC`/`Release` checks seed recovery):
   - Create/update `bootstrap/seed-compat/v<MAJOR>/` with a minimal bridge compiler subset + `std_min/` + `README.md` recording exact `Zynx-Seed` commit, build commands, and verified SHA-256 results.
2. **Avoid known `Zynx-Seed` incompatibilities** inside `seed-compat/` sources:
   - Do **not** cast `*T <-> int` (seed rejects with `E0209`).
   - Split long boolean `||` chains (`>= 14` terms triggers `0xC0000005` in `Zynx-Seed`-built `b_stage1.exe`; see [REFERENCE.md](REFERENCE.md)).
   - Do **not** use post-`77e879d` syntax absent from `Zynx-Seed`.
3. **Verify the emergency chain**:
   - Build `bridge_stage1` with `zynxc-seed` and `--std-dir bootstrap/seed-compat/v<MAJOR>/std_min`.
   - Build `bridge_stage2` with `bridge_stage1` (still from `v<MAJOR>/compiler_zx/zynx.zm` and `v<MAJOR>/std_min`).
   - Build `stage3` and `stage4` of current `compiler_zx/zynx.zm` with `--std-dir ./std` and confirm `sha256(stage3) == sha256(stage4)`.
4. Record exact pass/fail status honestly—never claim DDC passed without matching SHA-256 output.
