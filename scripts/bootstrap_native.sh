#!/usr/bin/env bash
# Zero-C-compiler native bootstrap entry point (forwarding wrapper).
#
# Delegates to `scripts/bootstrap_selfhosted.sh`:
#   bootstrap/stage0/zynxc-<target> -> zynxc_1 -> zynxc_2 == zynxc_3
#
# Note: The legacy Rust seed compiler (`bootstrap_rs/`) was split out to
# `Zynx-Seed`; `--with-rust-seed` is no longer supported in this repository.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

FORWARD_ARGS=()

while [ "$#" -gt 0 ]; do
    case "$1" in
        --with-rust-seed)
            echo "error: --with-rust-seed is no longer supported; bootstrap_rs/ moved to Zynx-Seed." >&2
            echo "hint: use 'ZYNX_SEED_DIR=../Zynx-Seed bash scripts/ddc_check.sh' for seed comparison," >&2
            echo "      or run 'bash scripts/bootstrap_selfhosted.sh' with a pinned stage0 binary." >&2
            exit 2
            ;;
        --publish-stage0)
            FORWARD_ARGS+=("--publish-stage0")
            shift
            ;;
        --stage0)
            if [ "$#" -lt 2 ]; then
                echo "error: --stage0 requires a path argument" >&2
                exit 2
            fi
            FORWARD_ARGS+=("--stage0" "$2")
            shift 2
            ;;
        --skip-stage0-hash)
            FORWARD_ARGS+=("--skip-stage0-hash")
            shift
            ;;
        -h|--help)
            cat <<'EOF'
Usage: scripts/bootstrap_native.sh [options]

Forwards to scripts/bootstrap_selfhosted.sh using the pinned stage0 compiler
(no Rust toolchain required):
  bash scripts/bootstrap_native.sh

Options:
  --publish-stage0      Install verified stage2 as bootstrap/stage0/zynxc-<target>
  --stage0 <path>       Pass explicit stage0 binary to bootstrap_selfhosted.sh
  --skip-stage0-hash    Skip stage0 hash check in self-hosted mode
  -h, --help            Show this help

The legacy --with-rust-seed branch was removed after splitting bootstrap_rs/
into Zynx-Seed; use scripts/ddc_check.sh with ZYNX_SEED_DIR=../Zynx-Seed instead.
EOF
            exit 0
            ;;
        *)
            echo "error: unknown option '$1'" >&2
            exit 2
            ;;
    esac
done

exec bash "$REPO_ROOT/scripts/bootstrap_selfhosted.sh" ${FORWARD_ARGS[@]+"${FORWARD_ARGS[@]}"}
