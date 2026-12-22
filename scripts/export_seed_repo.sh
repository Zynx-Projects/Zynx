#!/usr/bin/env bash
# Export a clean, standalone snapshot of the Rust seed compiler (`bootstrap_rs/`)
# and differential oracle harness for archival in `Zynx-Seed`.
# Set `ZYNX_SEED_REMOTE` in the environment to record an archive remote URL.
#
# This script ONLY writes to a local target directory; it NEVER runs `git push`.
#
# Usage:
#   bash scripts/export_seed_repo.sh <output_dir>

set -euo pipefail

if [ "$#" -ne 1 ]; then
    echo "Usage: bash scripts/export_seed_repo.sh <output_dir>" >&2
    exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_DIR="$1"

mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"

if [ "$OUT_DIR" = "$ROOT" ]; then
    echo "error: output directory must be outside the main Zynx workspace" >&2
    exit 2
fi

SRC_COMMIT="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo "unknown")"

echo "Exporting Zynx-Seed archive snapshot..."
echo "  Source repo  : $ROOT"
echo "  Source commit: $SRC_COMMIT"
echo "  Destination  : $OUT_DIR"

rm -rf "$OUT_DIR/bootstrap_rs" "$OUT_DIR/runtime" "$OUT_DIR/std" "$OUT_DIR/tests" "$OUT_DIR/scripts"
mkdir -p "$OUT_DIR/scripts"

cp "$ROOT/Cargo.toml" "$OUT_DIR/Cargo.toml"
if [ -f "$ROOT/Cargo.lock" ]; then
    cp "$ROOT/Cargo.lock" "$OUT_DIR/Cargo.lock"
fi
cp -R "$ROOT/bootstrap_rs" "$OUT_DIR/bootstrap_rs"
cp -R "$ROOT/runtime" "$OUT_DIR/runtime"
cp -R "$ROOT/std" "$OUT_DIR/std"
cp -R "$ROOT/tests" "$OUT_DIR/tests"
cp "$ROOT/scripts/bootstrap_native.sh" "$OUT_DIR/scripts/bootstrap_native.sh"
cp "$ROOT/scripts/bootstrap_native.ps1" "$OUT_DIR/scripts/bootstrap_native.ps1"

cat > "$OUT_DIR/SEED_PROVENANCE.txt" <<EOF
upstream_repo = Zynx
seed_remote   = ${ZYNX_SEED_REMOTE:-unconfigured}
source_commit = $SRC_COMMIT
EOF

cat > "$OUT_DIR/README.md" <<'EOF'
# Zynx-Seed (Archived Rust Bootstrap Compiler & Differential Oracle)

This repository archives the zero-dependency Rust seed compiler (`bootstrap_rs/`,
`#![forbid(unsafe_code)]`) and legacy C99 runtime (`runtime/`) used to bootstrap
Zynx and act as an independent differential oracle against the self-hosted
`zynxc` compiler in the main `Zynx` repository.

## Role

- Normal Zynx builds, CI, and releases do **not** require Rust or this repository;
  they bootstrap from the pinned `stage0` binary listed in `bootstrap/bootstrap.lock`.
- This repository is kept for:
  1. Re-generating a fresh `stage0` from scratch if ever needed;
  2. Running periodic differential verification (`seed` vs `self-hosted`).

## Usage

```bash
cargo test --workspace
cargo build --release -p zynxc-seed
```
EOF

echo "Export complete: $OUT_DIR"
echo "Note: review and commit/push manually inside $OUT_DIR when archiving to Zynx-Seed."
