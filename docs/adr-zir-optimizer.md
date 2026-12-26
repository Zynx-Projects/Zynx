# ADR: ZIR (Zynx Intermediate Representation) & Optimizer Pipeline

- **Status**: Opt-in Prototype Implemented on x86-64 and ARM64 (`compiler_zx/zir.zx`, `--zir`, `--emit=zir`; version held at `0.6.0-beta.1`)
- **Implemented Scope**: Flat-pool block-parameter SSA lowering for scalar functions (`TY_INT`/`TY_BOOL`/`TY_FLOAT`/`TY_VOID`), IR verifier, intra-block `mem2reg` forwarding, constant folding (preserving exit-101 traps; floats never folded to preserve NaN/`-0.0`/rounding), algebraic simplification, copy prop, dead-store/DCE, unreachable-block pruning, target-aware LSRA (Win64 6 regs / SysV 4 regs / ARM64 9 regs `X19..X27`), and ABI v1 x86-64 + ARM64 emission (`sumLoop` compiles with `spills=0`; all 35 `tests/cases/*.zx` `.out` tests pass under `--zir -O2`; `037_zir_float` and `014_reg_loop_opt` verified across Windows/Linux/macOS-ARM64 binary format checks).
- **Remaining Work**: Aggregate/address-taken SSA lowering, LICM/dominance-based bounds-check elimination, register-pair aggregate ABI, native ARM64/Linux runtime validation on CI runners, and v0.8 SIMD vectorization.
- **Target Version**: v0.7 (ZIR + SSA + linear-scan RA) / v0.8 (optional SIMD vectorization)
- **Context**: Zynx v0.6 plan item #11

## 1. Problem Statement

Through v0.6, `compiler_zx` lowers AST nodes directly to target machine code in two separate backends (`compiler_zx/native/codegen_x64.zx` and `compiler_zx/native/codegen_arm64.zx`):

- **No shared IR or SSA form**: optimizations such as constant folding, copy propagation, LICM, dead-code elimination, and inlining would have to be duplicated across both backends.
- **Stack-slot default lowering**: general expressions spill intermediates to frame slots; only call-free, branch-free scalar `while` loops receive register promotion via `xg_try_emit_reg_loop` (x86-64) and `ag_try_emit_reg_loop` (ARM64).
- **No SIMD / vectorization**: dense numeric loops (such as `Matrix::mulInto`) execute scalar IEEE-754 instructions.
- **ABI lowering**: structs and multi-field aggregates pass and return through memory slots and hidden `sret` pointers rather than register pairs.

At the same time, Zynx's core constraint remains unchanged: **pure Zynx, zero LLVM/GCC/Rust/Python dependencies, deterministic self-hosted builds, and fast compile times**.

## 2. Decision

Introduce a compact, flat-array, target-independent **Zynx IR (`ZIR`)** layer between `sema.zx` and the native backends, built incrementally without abandoning the existing direct-lowering fast path until parity is proven.

```text
AST + Sema tables
      │
      ▼
  zir_lower.zx   ──►  ZIR (CFG of basic blocks, typed virtual registers, SSA phi/block params)
      │
      ▼
   zir_opt.zx    ──►  Deterministic pass pipeline (gated by --opt=0|1|2, off under -g)
      │
      ▼
   zir_lsra.zx   ──►  Whole-function linear-scan register allocation (target reg class tables)
      │
      ├──► codegen_x64.zx   (Win64 / SysV ABI emitter)
      └──► codegen_arm64.zx (AAPCS64 / Apple Silicon ABI emitter)
```

## 3. ZIR Representation

To stay Stage0-friendly, cache-local, and zero-allocation-churn (matching `ast.zx` / `sema.zx` design):

- **Block-parameter SSA** (Cranelift/MLIR style) instead of classic `phi` nodes: each basic block declares typed parameters (`bb_params`), and branch/jump terminators pass explicit arguments. This avoids edge-splitting headaches during destruction and keeps verification trivial.
- **Flat pool storage**:
  - `g_zir_fns` (`fn_id`, `entry_bb`, `bb_start/len`, `vreg_start/len`, `sig_id`)
  - `g_zir_bbs` (`param_start/len`, `inst_start/len`, `term_kind`, `succ0/1`, `arg_start/len`)
  - `g_zir_insts` (`op`, `ty_kind`, `dst_vreg`, `a`, `b`, `aux`)
- **Core value types**: `I8`, `I16`, `I32`, `I64`, `F32`, `F64`, `PTR`, `AGG(layout_id)`. High-level language constructs (`dropInPlace`, closure `env_ptr` RC retain/release, `try` propagation, slice fat pointers) are explicitly lowered before optimization so passes never violate RAII drop ordering.
- **Determinism guarantee**: all block IDs, vreg IDs, and pass traversal orders are dense sequential integers; no hash-map iteration order ever influences instruction emission.

## 4. Optimization Pass Pipeline (`--opt=0|1|2`)

- **`--opt=0` (and `-g` debug mode)**: lowering + trivial stack-slot RA only; exact source-line mapping preserved for DWARF v4 (`zxdb`).
- **`--opt=1` (default release/normal build)**:
  1. `mem2reg` (promote non-address-taken scalar locals to block-parameter SSA).
  2. Constant folding & algebraic simplification (strictly preserving signed overflow / IEEE-754 NaN and `-0.0` semantics).
  3. Local copy propagation & dead-instruction / unreachable-block elimination.
  4. Whole-function Linear Scan Register Allocation (LSRA) with spill-weight heuristics biased toward loop depth.
- **`--opt=2` (opt-in)**:
  1. Loop-Invariant Code Motion (LICM) for pure, non-trapping ops.
  2. Small-function inlining (non-recursive, callee size below fixed instruction budget, respecting `@allow(...)` and DWARF inline markers).
  3. Bounds-check / redundant-load elimination under proven dominance.

## 5. Target Register Classes & ABI Improvements

- **x86-64**: caller-saved scratch + callee-saved allocatable pools respecting Win64 (`RBX, RDI, RSI, R12..R15, XMM6..XMM15`) vs SysV (`RBX, R12..R15`).
- **ARM64**: allocatable callee-saved `X19..X28` and `D8..D15`, preserving `X16/X17` for veneer/offset synthesis, `X29/X30` for frame/link registers, and 16-byte `SP` alignment.
- **Aggregate ABI follow-up**: once `ZIR` tracks `AGG(layout_id)` sizes, lower 2-word structs (such as `str`, `[]T`, `Fn`, small tuples/Results) directly into register pairs (`RAX:RDX` / `X0:X1`) behind a versioned ABI check.

## 6. Optional SSE2 / AVX2 / NEON Vectorization (v0.8)

Vectorization is explicitly deferred past v0.7 and **must remain sound**:

- Requires **explicit no-alias proof** (disjoint base pointers proven by loop guard check, or an explicit opt-in language/attribute contract) before emitting packed loads/stores.
- Targets baseline `SSE2` (always present on x86-64) and `NEON` (always present on ARM64) first; `AVX2` dispatch requires runtime CPUID detection with a scalar/SSE2 fallback to keep binaries portable.
- Runtime floating-point reassociation (`-ffast-math`-style) is **never** enabled by default.

## 7. Verification & Migration Strategy

1. **Differential testing**: compile the entire `zxtest` corpus under both legacy direct lowering and ZIR (`--opt=0/1/2`) and require byte-identical stdout/stderr/exit codes.
2. **IR verifier**: assert SSA dominance, block-param arity/types, and balanced `dropInPlace` edges after every pass.
3. **Bootstrap fixed point**: maintain `stage2 == stage3` SHA-256 identity at every milestone; keep `ZIR` strictly opt-in until `stage2` compiles itself cleanly through ZIR.
4. **Interim v0.6 step**: extend `mini-LSRA` loop promotion to ARM64 (`ag_try_emit_reg_loop` using `X19..X23` and `D8..D15`) so both architectures share comparable scalar hot-loop behavior before ZIR lands.

## 8. Consequences

- **Positive**: single place for scalar optimizations, whole-function RA on both x86-64 and ARM64, clean path to SIMD and register-pair struct returns, zero external dependencies.
- **Negative**: adds ~3–4k LOC to `compiler_zx/` and requires Stage0-compatible coding discipline until the next seed cut.
