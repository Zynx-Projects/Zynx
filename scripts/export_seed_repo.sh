#!/usr/bin/env bash
# SPDX-License-Identifier: MIT OR Apache-2.0
# Export a clean, standalone snapshot of the Rust seed compiler (`bootstrap_rs/`)
# and differential oracle harness for archival in `Zynx-Seed`
# (https://github.com/Zynx-Projects/Seed.git, mirror: https://github.com/Zynx-Projects/Seed.git).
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
for lic in LICENSE-MIT LICENSE-APACHE; do
    if [ -f "$ROOT/$lic" ]; then
        cp "$ROOT/$lic" "$OUT_DIR/$lic"
    fi
done
cat > "$OUT_DIR/LICENSE" <<'EOF'
SPDX-License-Identifier: MIT OR Apache-2.0

Copyright (c) 2026 Zynx-Projects, CreationWong, and contributors

This project (the archived Zynx-Seed Rust bootstrap compiler and legacy C99
runtime) is dual-licensed under either of:

  * MIT License (see LICENSE-MIT)
  * Apache License, Version 2.0 (see LICENSE-APACHE)

at your option.

Compiler Output Clarification:

  Programs compiled with zynxc, including any standard library code
  incorporated into them, are not subject to this license and may be
  distributed under any terms, without attribution.

---

本项目（Zynx-Seed 归档 Rust 种子编译器及历史 C99 运行时）采用
MIT OR Apache-2.0 双许可，你可以任选其一遵守：

  * MIT 许可证：见 LICENSE-MIT
  * Apache License 2.0：见 LICENSE-APACHE

编译产物说明：

  用 zynxc 编译出的程序（包括其中包含的标准库代码）不受本许可约束，
  可按任意条款分发，无需署名。
EOF
cp -R "$ROOT/bootstrap_rs" "$OUT_DIR/bootstrap_rs"
cp -R "$ROOT/runtime" "$OUT_DIR/runtime"
cp -R "$ROOT/std" "$OUT_DIR/std"
cp -R "$ROOT/tests" "$OUT_DIR/tests"
cp "$ROOT/scripts/bootstrap_native.sh" "$OUT_DIR/scripts/bootstrap_native.sh"
cp "$ROOT/scripts/bootstrap_native.ps1" "$OUT_DIR/scripts/bootstrap_native.ps1"

cat > "$OUT_DIR/SEED_PROVENANCE.txt" <<EOF
upstream_repo = Zynx
seed_remote   = https://github.com/Zynx-Projects/Seed.git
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

## License

`SPDX-License-Identifier: MIT OR Apache-2.0`

Copyright (c) 2026 Zynx-Projects, CreationWong, and contributors

Dual-licensed under either the [MIT License](LICENSE-MIT) or the
[Apache License, Version 2.0](LICENSE-APACHE), at your option (see [LICENSE](LICENSE)).

Programs compiled with zynxc, including any standard library code
incorporated into them, are not subject to this license and may be
distributed under any terms, without attribution.

用 zynxc 编译出的程序（包括其中包含的标准库代码）不受本许可约束，
可按任意条款分发，无需署名。
EOF

echo "Export complete: $OUT_DIR"
echo "Note: review and commit/push manually inside $OUT_DIR when archiving to Zynx-Seed."
