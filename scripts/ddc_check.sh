#!/usr/bin/env bash
# Diverse Double-Compilation (DDC) trust-anchor check:
# Compiles the current compiler_zx/ through TWO independent bootstrap chains:
#   Chain A: pinned bootstrap/stage0/zynxc-<target> -> A_stage1 -> A_stage2
#   Chain B: archived Rust seed (../Zynx-Seed)       -> B_stage1 -> B_stage2
# If sha256(A_stage2) == sha256(B_stage2), the pinned stage0 binary cannot be
# injecting any hidden backdoor (Ken Thompson "Trusting Trust" defense).
#
# Note: Zynx-Seed is frozen at source_commit 77e879d (archive HEAD 03c1d25).
# When current compiler_zx/ or std/ exceeds Zynx-Seed (e.g., E0209 casts in
# std/mem.zx or 14-term || chain crash in b_stage1), run Chain B through the
# per-major pure-Zynx bridge in bootstrap/seed-compat/v<MAJOR>/ (see docs/release.md §3):
#   Zynx-Seed -> bridge_stage1 -> bridge_stage2 (std_min/) -> current stage3 == stage4.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SEED_DIR="${ZYNX_SEED_DIR:-$REPO_ROOT/../Zynx-Seed}"
OUT_DIR="$REPO_ROOT/target/ddc"
mkdir -p "$OUT_DIR"

HOST_OS="$(uname -s)"
HOST_ARCH="$(uname -m)"
case "$HOST_OS-$HOST_ARCH" in
    Linux-x86_64|Linux-amd64) TARGET="linux-x64" ;;
    Linux-aarch64|Linux-arm64) TARGET="linux-arm64" ;;
    Darwin-arm64|Darwin-aarch64) TARGET="macos-arm64" ;;
    *)
        echo "error: unsupported host '$HOST_OS-$HOST_ARCH'" >&2
        exit 1
        ;;
esac

hash_file() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d' ' -f1
    else
        shasum -a 256 "$1" | cut -d' ' -f1
    fi
}

STAGE0="$REPO_ROOT/bootstrap/stage0/zynxc-$TARGET"
if [ ! -x "$STAGE0" ]; then
    echo "error: missing stage0 binary: $STAGE0" >&2
    exit 1
fi
if [ ! -d "$SEED_DIR/bootstrap_rs" ]; then
    echo "error: Zynx-Seed repository not found at $SEED_DIR (set ZYNX_SEED_DIR)" >&2
    exit 1
fi

echo "[DDC 1/3] Chain A (pinned stage0 -> stage1 -> stage2)..."
env -i PATH="" "$STAGE0" build --target "$TARGET" --std-dir "$REPO_ROOT/std" "$REPO_ROOT/compiler_zx/zynx.zm" -o "$OUT_DIR/a_stage1"
chmod +x "$OUT_DIR/a_stage1"
env -i PATH="" "$OUT_DIR/a_stage1" build --target "$TARGET" --std-dir "$REPO_ROOT/std" "$REPO_ROOT/compiler_zx/zynx.zm" -o "$OUT_DIR/a_stage2"
chmod +x "$OUT_DIR/a_stage2"
HASH_A="$(hash_file "$OUT_DIR/a_stage2")"
echo "  Chain A stage2 sha256: $HASH_A"

echo "[DDC 2/3] Chain B (Rust seed -> stage1 -> stage2)..."
(cd "$SEED_DIR" && cargo build --release -p zynxc-seed)
SEED_BIN="$SEED_DIR/target/release/zynxc-seed"
"$SEED_BIN" build --target "$TARGET" --std-dir "$REPO_ROOT/std" "$REPO_ROOT/compiler_zx/zynx.zm" -o "$OUT_DIR/b_stage1"
chmod +x "$OUT_DIR/b_stage1"
env -i PATH="" "$OUT_DIR/b_stage1" build --target "$TARGET" --std-dir "$REPO_ROOT/std" "$REPO_ROOT/compiler_zx/zynx.zm" -o "$OUT_DIR/b_stage2"
chmod +x "$OUT_DIR/b_stage2"
HASH_B="$(hash_file "$OUT_DIR/b_stage2")"
echo "  Chain B stage2 sha256: $HASH_B"

echo "[DDC 3/3] Comparing Chain A vs Chain B..."
if [ "$HASH_A" != "$HASH_B" ]; then
    echo "DDC FAILED: Chain A stage2 != Chain B stage2" >&2
    exit 1
fi
echo "DDC VERIFIED: sha256(Chain A stage2) == sha256(Chain B stage2) == $HASH_A"
