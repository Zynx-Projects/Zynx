#!/usr/bin/env bash
# Rust-free, zero-C-compiler self-hosted bootstrap:
#   bootstrap/stage0/zynxc-<target> (verified against bootstrap/bootstrap.lock)
#     -> zynxc_1
#     -> zynxc_2
#     -> zynxc_3  (must be byte-for-byte identical to zynxc_2)
#     -> target/bootstrap-native/zynxc (published only after all checks pass)
#
# `PATH` is cleared for every compiler invocation so no `cc`/`gcc`/`clang`/`cargo` is used.
set -euo pipefail
shopt -s nullglob
export ZYNX_NO_SYSTEM_PKGS=1
export ZYNX_NO_PRELUDE=1

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

LOCK_FILE="$REPO_ROOT/bootstrap/bootstrap.lock"
STAGE0_OVERRIDE="${ZYNX_STAGE0:-}"
SKIP_STAGE0_HASH=0
PUBLISH_STAGE0=0
WITH_WASM=0

while [ "$#" -gt 0 ]; do
    case "$1" in
        --stage0)
            if [ "$#" -lt 2 ]; then
                echo "error: --stage0 requires a path argument" >&2
                exit 2
            fi
            STAGE0_OVERRIDE="$2"
            shift 2
            ;;
        --skip-stage0-hash)
            SKIP_STAGE0_HASH=1
            shift
            ;;
        --publish-stage0)
            PUBLISH_STAGE0=1
            shift
            ;;
        --with-wasm)
            WITH_WASM=1
            shift
            ;;
        -h|--help)
            cat <<'EOF'
Usage: scripts/bootstrap_selfhosted.sh [options]

Options:
  --stage0 <path>       Use an explicit stage0 zynxc binary
  --skip-stage0-hash    Skip verifying stage0 against bootstrap/bootstrap.lock
  --publish-stage0      Also install verified stage2 as bootstrap/stage0/zynxc-<target>
  -h, --help            Show this help
EOF
            exit 0
            ;;
        *)
            echo "error: unknown option '$1'" >&2
            exit 2
            ;;
    esac
done

OUT_ROOT="$REPO_ROOT/target/bootstrap-native"
STAGE1_DIR="$OUT_ROOT/stage1"
STAGE2_DIR="$OUT_ROOT/stage2"
STAGE3_DIR="$OUT_ROOT/stage3"
VERIFY_DIR="$OUT_ROOT/verify"
SOURCE="$REPO_ROOT/compiler_zx/zynx.zm"
STD_DIR="$REPO_ROOT/std"

mkdir -p "$STAGE1_DIR" "$STAGE2_DIR" "$STAGE3_DIR" "$VERIFY_DIR"

HOST_OS="$(uname -s)"
HOST_ARCH="$(uname -m)"
case "$HOST_OS-$HOST_ARCH" in
    Linux-x86_64|Linux-amd64) TARGET="linux-x64" ;;
    Linux-aarch64|Linux-arm64) TARGET="linux-arm64" ;;
    Linux-i386|Linux-i486|Linux-i586|Linux-i686) TARGET="linux-x86" ;;
    Linux-armv7l|Linux-armv7|Linux-armv6l|Linux-arm) TARGET="linux-arm" ;;
    Darwin-arm64|Darwin-aarch64) TARGET="macos-arm64" ;;
    *)
        echo "error: unsupported host '$HOST_OS-$HOST_ARCH'" >&2
        echo "supported hosts: Linux x86_64/ARM64/x86/ARMv7, macOS ARM64 (Windows: scripts/bootstrap_selfhosted.ps1)" >&2
        exit 1
        ;;
esac
IS_32BIT_TARGET=0
case "$TARGET" in
    linux-x86|linux-arm) IS_32BIT_TARGET=1 ;;
esac

hash_file() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d' ' -f1
    else
        shasum -a 256 "$1" | cut -d' ' -f1
    fi
}

hash_std_tree() {
    local files
    files="$(cd "$STD_DIR" && LC_ALL=C find . -maxdepth 2 -type f \( -name '*.zx' -o -name 'std.zm' -o -name 'mod.zm' \) | LC_ALL=C sort)"
    local manifest=""
    local rel
    while IFS= read -r rel; do
        [ -n "$rel" ] || continue
        local h
        h="$(hash_file "$STD_DIR/${rel#./}")"
        manifest="${manifest}${h}  ${rel#./}"$'\n'
    done <<< "$files"
    if command -v sha256sum >/dev/null 2>&1; then
        printf '%s' "$manifest" | sha256sum | cut -d' ' -f1
    else
        printf '%s' "$manifest" | shasum -a 256 | cut -d' ' -f1
    fi
}

lock_get() {
    local key="$1"
    if [ ! -f "$LOCK_FILE" ]; then
        return 1
    fi
    awk -F'=' -v k="$key" '
        /^[ \t]*#/ || /^[ \t]*$/ { next }
        {
            f = $1
            gsub(/^[ \t]+|[ \t]+$/, "", f)
            if (f == k) {
                v = $2
                gsub(/^[ \t]+|[ \t]+$/, "", v)
                print v
                exit 0
            }
        }
    ' "$LOCK_FILE"
}

EXPECTED_HASH="$(lock_get "$TARGET" || true)"
STAGE0_VERSION="$(lock_get "stage0_version" || echo "0.1.0")"
DEFAULT_STAGE0="$REPO_ROOT/bootstrap/stage0/zynxc-$TARGET"
FALLBACK_STAGE0="$REPO_ROOT/bootstrap/stage0/zynxc"

if [ -n "$STAGE0_OVERRIDE" ]; then
    STAGE0_EXE="$STAGE0_OVERRIDE"
elif [ -x "$DEFAULT_STAGE0" ]; then
    STAGE0_EXE="$DEFAULT_STAGE0"
elif [ -x "$FALLBACK_STAGE0" ]; then
    STAGE0_EXE="$FALLBACK_STAGE0"
else
    STAGE0_EXE="$DEFAULT_STAGE0"
    if [ -n "${ZYNX_STAGE0_URL:-}" ] || [ -n "${ZYNX_STAGE0_BASE_URL:-}" ]; then
        mkdir -p "$(dirname "$STAGE0_EXE")"
        DOWNLOAD_URL="${ZYNX_STAGE0_URL:-${ZYNX_STAGE0_BASE_URL%/}/zynxc-$TARGET}"
        echo "[0/5] Downloading stage0 ($TARGET) from $DOWNLOAD_URL..."
        if command -v curl >/dev/null 2>&1; then
            curl -fsSL "$DOWNLOAD_URL" -o "$STAGE0_EXE"
        elif command -v wget >/dev/null 2>&1; then
            wget -qO "$STAGE0_EXE" "$DOWNLOAD_URL"
        else
            echo "error: neither curl nor wget is available to download stage0" >&2
            exit 1
        fi
        chmod +x "$STAGE0_EXE"
    fi
fi

if [ ! -x "$STAGE0_EXE" ]; then
    echo "error: stage0 compiler not found or not executable: $STAGE0_EXE" >&2
    if [ "$IS_32BIT_TARGET" -eq 1 ]; then
        echo "hint: 32-bit stage0 anchor targets v0.7.0-alpha.2 (no pre-verified hash is pinned in bootstrap/bootstrap.lock yet)." >&2
        echo "      Cross-compile from a 64-bit host: zynxc build --std-dir std --target $TARGET compiler_zx/zynx.zm -o $STAGE0_EXE" >&2
        echo "      Then run with --stage0 $STAGE0_EXE --skip-stage0-hash (see bootstrap/README.md)." >&2
    else
        echo "hint: download stage0-zynxc-$TARGET from release artifacts into bootstrap/stage0/" >&2
        echo "      or pass --stage0 <path> / set ZYNX_STAGE0=<path> / set ZYNX_STAGE0_BASE_URL=<url>" >&2
        echo "      (for archived Rust seed comparison, use ZYNX_SEED_DIR=../Zynx-Seed bash scripts/ddc_check.sh)" >&2
    fi
    exit 1
fi

echo "[0/5] Verifying stage0 ($TARGET, lock v$STAGE0_VERSION)..."
ACTUAL_STAGE0_HASH="$(hash_file "$STAGE0_EXE")"
echo "  stage0 binary : $STAGE0_EXE"
echo "  stage0 sha256 : $ACTUAL_STAGE0_HASH"
if [ "$SKIP_STAGE0_HASH" -eq 0 ]; then
    if [ -z "$EXPECTED_HASH" ]; then
        if [ "$IS_32BIT_TARGET" -eq 1 ]; then
            echo "error: missing '$TARGET' checksum in $LOCK_FILE (32-bit anchor targets v0.7.0-alpha.2; pass --skip-stage0-hash until pinned, see bootstrap/README.md)" >&2
        else
            echo "error: missing '$TARGET' checksum in $LOCK_FILE" >&2
        fi
        exit 1
    fi
    if [ "$ACTUAL_STAGE0_HASH" != "$EXPECTED_HASH" ]; then
        echo "error: stage0 SHA-256 mismatch against $LOCK_FILE" >&2
        echo "  expected: $EXPECTED_HASH" >&2
        echo "  actual  : $ACTUAL_STAGE0_HASH" >&2
        exit 1
    fi
    echo "  STAGE0 LOCK VERIFIED"
    EXPECTED_STD_HASH="$(lock_get "std_hash" || true)"
    if [ -n "$EXPECTED_STD_HASH" ]; then
        ACTUAL_STD_HASH="$(hash_std_tree)"
        echo "  std/ sha256   : $ACTUAL_STD_HASH"
        if [ "$ACTUAL_STD_HASH" != "$EXPECTED_STD_HASH" ]; then
            echo "error: std/ tree SHA-256 mismatch against $LOCK_FILE" >&2
            echo "  expected: $EXPECTED_STD_HASH" >&2
            echo "  actual  : $ACTUAL_STD_HASH" >&2
            echo "  pass --skip-stage0-hash to bypass during local std/ development" >&2
            exit 1
        fi
        echo "  STD TREE LOCK VERIFIED"
    fi
else
    echo "  [WARN] stage0 checksum verification skipped (--skip-stage0-hash)"
fi

stage() {
    local compiler="$1"
    local output="$2"
    local label="$3"
    local opt_flag="${4:-}"
    local repro_flag="${5:-}"
    local args=("build")
    if [ -n "$opt_flag" ]; then
        args+=("$opt_flag")
    fi
    if [ -n "$repro_flag" ]; then
        args+=("$repro_flag")
    fi
    args+=("--std-dir" "$STD_DIR" "--target" "$TARGET" "$SOURCE" "-o" "$output")
    echo "[$label] $compiler -> $output"
    PATH="" "$compiler" "${args[@]}"
    if [ ! -f "$output" ]; then
        echo "$label produced no output binary" >&2
        exit 1
    fi
    chmod +x "$output"
}

STAGE1_EXE="$STAGE1_DIR/zynxc_1"
STAGE2_EXE="$STAGE2_DIR/zynxc_2"
STAGE3_EXE="$STAGE3_DIR/zynxc_3"
FINAL_EXE="$OUT_ROOT/zynxc"

stage "$STAGE0_EXE" "$STAGE1_EXE" "1/5 stage0 -> zynxc_1"
stage "$STAGE1_EXE" "$STAGE2_EXE" "2/5 zynxc_1 -> zynxc_2" "-O2" "--reproducible"
stage "$STAGE2_EXE" "$STAGE3_EXE" "3/5 zynxc_2 -> zynxc_3" "-O2" "--reproducible"

echo "[4/5] Verifying SHA-256 fixed point (stage2 == stage3)..."
HASH2="$(hash_file "$STAGE2_EXE")"
HASH3="$(hash_file "$STAGE3_EXE")"
echo "  stage2/zynxc_2 : $HASH2"
echo "  stage3/zynxc_3 : $HASH3"
if [ "$HASH2" != "$HASH3" ]; then
    echo "native fixed point violated: sha256(zynxc_2) != sha256(zynxc_3)" >&2
    exit 1
fi
echo "  FIXED POINT VERIFIED: sha256(zynxc_2) == sha256(zynxc_3)"

echo "[5/5] Building & running pure-Zynx tools (zxtest + zxfmt + zxdb + zxprof + zxpkg + zxdoc)..."
ZXTEST_STAGE2_EXE="$VERIFY_DIR/zxtest"
ZXTEST_FINAL_EXE="$OUT_ROOT/zxtest"
ZXFMT_STAGE2_EXE="$VERIFY_DIR/zxfmt"
ZXFMT_FINAL_EXE="$OUT_ROOT/zxfmt"
ZXDB_STAGE2_EXE="$VERIFY_DIR/zxdb"
ZXDB_FINAL_EXE="$OUT_ROOT/zxdb"
ZXPROF_STAGE2_EXE="$VERIFY_DIR/zxprof"
ZXPROF_FINAL_EXE="$OUT_ROOT/zxprof"
ZXPKG_STAGE2_EXE="$VERIFY_DIR/zxpkg"
ZXPKG_FINAL_EXE="$OUT_ROOT/zxpkg"
ZXDOC_STAGE2_EXE="$VERIFY_DIR/zxdoc"
ZXDOC_FINAL_EXE="$OUT_ROOT/zxdoc"
PATH="" "$STAGE2_EXE" build -O2 --std-dir "$STD_DIR" --target "$TARGET" "$REPO_ROOT/tools/zxtest/zxtest.zm" -o "$ZXTEST_STAGE2_EXE"
PATH="" "$STAGE2_EXE" build -O2 --std-dir "$STD_DIR" --target "$TARGET" "$REPO_ROOT/tools/zxfmt/zxfmt.zm" -o "$ZXFMT_STAGE2_EXE"
PATH="" "$STAGE2_EXE" build -O2 --std-dir "$STD_DIR" --target "$TARGET" "$REPO_ROOT/tools/zxdb/zxdb.zm" -o "$ZXDB_STAGE2_EXE"
PATH="" "$STAGE2_EXE" build -O2 --std-dir "$STD_DIR" --target "$TARGET" "$REPO_ROOT/tools/zxprof/zxprof.zm" -o "$ZXPROF_STAGE2_EXE"
PATH="" "$STAGE2_EXE" build -O2 --std-dir "$STD_DIR" --target "$TARGET" "$REPO_ROOT/tools/zxpkg/zxpkg.zm" -o "$ZXPKG_STAGE2_EXE"
PATH="" "$STAGE2_EXE" build -O2 --std-dir "$STD_DIR" --target "$TARGET" "$REPO_ROOT/tools/zxdoc/zxdoc.zm" -o "$ZXDOC_STAGE2_EXE"
chmod +x "$ZXTEST_STAGE2_EXE" "$ZXFMT_STAGE2_EXE" "$ZXDB_STAGE2_EXE" "$ZXPROF_STAGE2_EXE" "$ZXPKG_STAGE2_EXE" "$ZXDOC_STAGE2_EXE"
"$ZXTEST_STAGE2_EXE" --zynxc "$STAGE2_EXE" --std-dir "$STD_DIR" --root "$REPO_ROOT"
"$ZXFMT_STAGE2_EXE" --verify "$REPO_ROOT/tools/zxfmt/main.zx"
"$ZXFMT_STAGE2_EXE" --check "$REPO_ROOT/tools/zxfmt/main.zx"
"$ZXFMT_STAGE2_EXE" --verify "$REPO_ROOT/lib/zynx_syntax/lexer.zx"
"$ZXFMT_STAGE2_EXE" --verify "$REPO_ROOT/lib/zynx_syntax/cst.zx"
echo "  [PASS] zxfmt self-check & CST/idempotence/comment verification"
DBG_SAMPLE_MAC="$VERIFY_DIR/dbg_sample_mac"
DBG_SAMPLE_LIN="$VERIFY_DIR/dbg_sample_lin"
DBG_SAMPLE_LIN_ARM64="$VERIFY_DIR/dbg_sample_lin_arm64"
DBG_SAMPLE_WIN="$VERIFY_DIR/dbg_sample_win.exe"
PATH="" "$STAGE2_EXE" build -g --std-dir "$STD_DIR" --target macos-arm64 "$REPO_ROOT/tests/cases/003_struct_ptr.zx" -o "$DBG_SAMPLE_MAC"
chmod +x "$DBG_SAMPLE_MAC"
PATH="" "$STAGE2_EXE" build -g --std-dir "$STD_DIR" --target linux-x64 "$REPO_ROOT/tests/cases/003_struct_ptr.zx" -o "$DBG_SAMPLE_LIN"
chmod +x "$DBG_SAMPLE_LIN"
PATH="" "$STAGE2_EXE" build -g --std-dir "$STD_DIR" --target linux-arm64 "$REPO_ROOT/tests/cases/003_struct_ptr.zx" -o "$DBG_SAMPLE_LIN_ARM64"
chmod +x "$DBG_SAMPLE_LIN_ARM64"
PATH="" "$STAGE2_EXE" build -g --std-dir "$STD_DIR" --target windows-x64 "$REPO_ROOT/tests/cases/003_struct_ptr.zx" -o "$DBG_SAMPLE_WIN"
INSPECT_MAC="$("$ZXDB_STAGE2_EXE" inspect "$DBG_SAMPLE_MAC")"
SYMS_LIN="$("$ZXDB_STAGE2_EXE" symbols "$DBG_SAMPLE_LIN")"
SYMS_LIN_ARM64="$("$ZXDB_STAGE2_EXE" symbols "$DBG_SAMPLE_LIN_ARM64")"
INSPECT_WIN="$("$ZXDB_STAGE2_EXE" inspect "$DBG_SAMPLE_WIN")"
SYMS_MAC="$("$ZXDB_STAGE2_EXE" symbols "$DBG_SAMPLE_MAC")"
case "$INSPECT_MAC" in *"struct Node (16 B)"*) ;; *) echo "zxdb inspect failed on Mach-O" >&2; exit 1 ;; esac
case "$SYMS_LIN" in *"sum_list"*) ;; *) echo "zxdb symbols failed on ELF64 x86-64" >&2; exit 1 ;; esac
case "$SYMS_LIN_ARM64" in *"sum_list"*) ;; *) echo "zxdb symbols failed on ELF64 arm64" >&2; exit 1 ;; esac
case "$INSPECT_WIN" in *"PE32+ (DWARF-in-PE)"*) ;; *) echo "zxdb inspect failed on PE32+" >&2; exit 1 ;; esac
MAIN_ADDR="$(printf '%s\n' "$SYMS_MAC" | awk '$3=="main"{print $1; exit}')"
A2L_MAC="$("$ZXDB_STAGE2_EXE" addr2line "$DBG_SAMPLE_MAC" "$MAIN_ADDR")"
case "$A2L_MAC" in *"003_struct_ptr.zx"*) ;; *) echo "zxdb addr2line failed on Mach-O: $A2L_MAC" >&2; exit 1 ;; esac
if [ "$TARGET" = "macos-arm64" ]; then
    DBG_RUN_SAMPLE="$DBG_SAMPLE_MAC"
elif [ "$TARGET" = "linux-arm64" ]; then
    DBG_RUN_SAMPLE="$DBG_SAMPLE_LIN_ARM64"
else
    DBG_RUN_SAMPLE="$DBG_SAMPLE_LIN"
fi
RUN_HOST="$("$ZXDB_STAGE2_EXE" run "$DBG_RUN_SAMPLE" --break sum_list)"
case "$RUN_HOST" in *"breakpoint #1 set at sum_list"*"process exited with code 0"*) ;; *) echo "zxdb run failed: $RUN_HOST" >&2; exit 1 ;; esac
rm -f "$DBG_SAMPLE_MAC" "$DBG_SAMPLE_LIN" "$DBG_SAMPLE_LIN_ARM64" "$DBG_SAMPLE_WIN"
echo "  [PASS] zxdb inspect/symbols/addr2line/run across Mach-O, ELF64 (x64/arm64), and DWARF-in-PE"
PROF_TRACE="$VERIFY_DIR/sample.zprof"
PROF_BIN="$VERIFY_DIR/prof_sample_bin"
PATH="" "$STAGE2_EXE" build --profile "$PROF_TRACE" --std-dir "$STD_DIR" --target "$TARGET" "$REPO_ROOT/tests/cases/003_struct_ptr.zx" -o "$PROF_BIN"
PROF_CHROME="$("$ZXPROF_STAGE2_EXE" chrome "$PROF_TRACE")"
PROF_FLAME="$("$ZXPROF_STAGE2_EXE" flamegraph "$PROF_TRACE")"
PROF_SUM="$("$ZXPROF_STAGE2_EXE" summary "$PROF_TRACE")"
case "$PROF_CHROME" in *'"traceEvents"'*'"name":"sema"'*) ;; *) echo "zxprof chrome failed: $PROF_CHROME" >&2; exit 1 ;; esac
case "$PROF_FLAME" in *"compile;sema"*) ;; *) echo "zxprof flamegraph failed: $PROF_FLAME" >&2; exit 1 ;; esac
case "$PROF_SUM" in *"NAME"*'codegen'*) ;; *) echo "zxprof summary failed: $PROF_SUM" >&2; exit 1 ;; esac
rm -f "$PROF_TRACE" "$PROF_BIN"
echo "  [PASS] zxprof chrome/flamegraph/summary from --profile ZPROF1 trace"
PKG_DEMO_DIR="$VERIFY_DIR/pkg_demo"
rm -rf "$PKG_DEMO_DIR"
"$ZXPKG_STAGE2_EXE" init demo --dir "$PKG_DEMO_DIR" >/dev/null
PKG_B1="$("$ZXPKG_STAGE2_EXE" build --dir "$PKG_DEMO_DIR" --zynxc "$STAGE2_EXE" --std-dir "$STD_DIR" --target "$TARGET")"
PKG_B2="$("$ZXPKG_STAGE2_EXE" build --dir "$PKG_DEMO_DIR" --zynxc "$STAGE2_EXE" --std-dir "$STD_DIR" --target "$TARGET")"
PKG_VER="$("$ZXPKG_STAGE2_EXE" verify --lock "$PKG_DEMO_DIR/zynx.lock")"
case "$PKG_B1" in *"built"*) ;; *) echo "zxpkg build 1 failed: $PKG_B1" >&2; exit 1 ;; esac
case "$PKG_B2" in *"cache hit"*) ;; *) echo "zxpkg incremental cache hit failed: $PKG_B2" >&2; exit 1 ;; esac
case "$PKG_VER" in *"verified 1 artifact"*) ;; *) echo "zxpkg verify failed: $PKG_VER" >&2; exit 1 ;; esac
rm -rf "$PKG_DEMO_DIR"
echo "  [PASS] zxpkg init/build/incremental-cache-hit/lock-verify"
"$ZXDOC_STAGE2_EXE" --check --check-markers "$REPO_ROOT/lib/zynx_syntax"
"$ZXDOC_STAGE2_EXE" --check --check-markers "$REPO_ROOT/tools/zxdoc"
echo "  [PASS] zxdoc comment & marker verification"
# Pure-Zynx binary & ZXA1 .zp format gate (zero Python dependency; mirrors scripts/bootstrap_selfhosted.ps1).
"$ZXTEST_STAGE2_EXE" --verify-binfmt -q \
    "$STAGE2_EXE" "$ZXTEST_STAGE2_EXE" "$ZXFMT_STAGE2_EXE" \
    "$ZXDB_STAGE2_EXE" "$ZXPROF_STAGE2_EXE" "$ZXPKG_STAGE2_EXE" "$ZXDOC_STAGE2_EXE"
ZP_SMOKE_DIR="$VERIFY_DIR/zp_smoke"
rm -rf "$ZP_SMOKE_DIR"
mkdir -p "$ZP_SMOKE_DIR/src"
cat > "$ZP_SMOKE_DIR/manifest.zm" <<'EOF'
name = "smoke"
version = "0.1.0"
kind = "lib"
exports = ["src/lib.zx"]

[dependencies]
EOF
cat > "$ZP_SMOKE_DIR/src/lib.zx" <<'EOF'
pub fn add(int a, int b) => int {
    return a + b;
}
EOF
"$ZXPKG_STAGE2_EXE" pack --dir "$ZP_SMOKE_DIR" -o "$ZP_SMOKE_DIR/smoke.zp" --zynxc "$STAGE2_EXE" --std-dir "$STD_DIR" >/dev/null
"$ZXTEST_STAGE2_EXE" --verify-binfmt -q "$ZP_SMOKE_DIR/smoke.zp"
SMOKE_INSP="$("$ZXPKG_STAGE2_EXE" inspect "$ZP_SMOKE_DIR/smoke.zp")"
case "$SMOKE_INSP" in *"source=ZXD1"*) ;; *) echo "zxpkg inspect missing ZXD1 on smoke artifact: $SMOKE_INSP" >&2; exit 1 ;; esac
rm -rf "$ZP_SMOKE_DIR"
echo "  [PASS] pure-Zynx canonical binary & ZXA1 .zp format checks"

echo "Publishing verified canonical compiler & tools..."
PUBLISH_DIR="$OUT_ROOT/.publish"
rm -rf "$PUBLISH_DIR" "$OUT_ROOT/.std-old"
mkdir -p "$PUBLISH_DIR/std"
cp -f "$STAGE2_EXE" "$PUBLISH_DIR/zynxc"
cp -f "$ZXTEST_STAGE2_EXE" "$PUBLISH_DIR/zxtest"
cp -f "$ZXFMT_STAGE2_EXE" "$PUBLISH_DIR/zxfmt"
cp -f "$ZXDB_STAGE2_EXE" "$PUBLISH_DIR/zxdb"
cp -f "$ZXPROF_STAGE2_EXE" "$PUBLISH_DIR/zxprof"
cp -f "$ZXPKG_STAGE2_EXE" "$PUBLISH_DIR/zxpkg"
cp -f "$ZXDOC_STAGE2_EXE" "$PUBLISH_DIR/zxdoc"
chmod +x "$PUBLISH_DIR/zynxc" "$PUBLISH_DIR/zxtest" "$PUBLISH_DIR/zxfmt" "$PUBLISH_DIR/zxdb" "$PUBLISH_DIR/zxprof" "$PUBLISH_DIR/zxpkg" "$PUBLISH_DIR/zxdoc"
cp -f "$STD_DIR"/std.zm "$PUBLISH_DIR/std/"
for sub in "$STD_DIR"/*/; do
    [ -d "$sub" ] || continue
    sub_name="$(basename "$sub")"
    mkdir -p "$PUBLISH_DIR/std/$sub_name"
    cp -f "$sub"/*.zx "$PUBLISH_DIR/std/$sub_name/"
    if [ -f "$sub/mod.zm" ]; then
        cp -f "$sub/mod.zm" "$PUBLISH_DIR/std/$sub_name/"
    fi
done
if [ -d "$OUT_ROOT/std" ]; then
    mv "$OUT_ROOT/std" "$OUT_ROOT/.std-old"
fi
mv "$PUBLISH_DIR/std" "$OUT_ROOT/std"
mv -f "$PUBLISH_DIR/zynxc" "$FINAL_EXE"
mv -f "$PUBLISH_DIR/zxtest" "$ZXTEST_FINAL_EXE"
mv -f "$PUBLISH_DIR/zxfmt" "$ZXFMT_FINAL_EXE"
mv -f "$PUBLISH_DIR/zxdb" "$ZXDB_FINAL_EXE"
mv -f "$PUBLISH_DIR/zxprof" "$ZXPROF_FINAL_EXE"
mv -f "$PUBLISH_DIR/zxpkg" "$ZXPKG_FINAL_EXE"
mv -f "$PUBLISH_DIR/zxdoc" "$ZXDOC_FINAL_EXE"
rm -rf "$PUBLISH_DIR" "$OUT_ROOT/.std-old"
if ! cmp -s "$FINAL_EXE" "$STAGE2_EXE"; then
    echo "canonical compiler differs from verified stage2" >&2
    exit 1
fi
echo "  Canonical native compiler : $FINAL_EXE"
echo "  Canonical native test tool: $ZXTEST_FINAL_EXE"
echo "  Canonical native formatter: $ZXFMT_FINAL_EXE"
echo "  Canonical native debugger : $ZXDB_FINAL_EXE"
echo "  Canonical native profiler : $ZXPROF_FINAL_EXE"
echo "  Canonical native pkg mgr  : $ZXPKG_FINAL_EXE"
echo "  Canonical native doc tool : $ZXDOC_FINAL_EXE"

if [ "$PUBLISH_STAGE0" -eq 1 ]; then
    mkdir -p "$REPO_ROOT/bootstrap/stage0"
    cp -f "$STAGE2_EXE" "$DEFAULT_STAGE0"
    chmod +x "$DEFAULT_STAGE0"
    echo "  Published stage0 binary: $DEFAULT_STAGE0 (sha256=$HASH2)"
fi

if [ "$WITH_WASM" -eq 1 ]; then
    echo ""
    echo "[wasm] Building zynxc.wasm and verifying fixed-point..."
    if ! command -v node >/dev/null 2>&1; then
        echo "  [skip] node not found; skipping WASM execution check"
    else
        WASM_OUT="$OUT_ROOT/zynxc.wasm"
        "$FINAL_EXE" build --std-dir "$REPO_ROOT/std" --target wasm32-browser \
            --wasm-stack-size 16777216 --wasm-initial-memory 512 \
            "$REPO_ROOT/compiler_zx/main.zx" -o "$WASM_OUT"
        node --input-type=module -e "
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { createZynxHost, ZynxVfs } from './web/zynx-host.mjs';
const dec = new TextDecoder();
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex');
function mountDir(vfs, hostDir, vDir) {
  for (const ent of fs.readdirSync(hostDir, { withFileTypes: true })) {
    const hp = path.join(hostDir, ent.name);
    const vp = vDir + '/' + ent.name;
    if (ent.isDirectory()) mountDir(vfs, hp, vp);
    else if (ent.name.endsWith('.zx') || ent.name.endsWith('.zm')) vfs.writeFile(vp, fs.readFileSync(hp));
  }
}
const gen1 = fs.readFileSync('$WASM_OUT');
const runSelf = async (bin) => {
  const vfs = new ZynxVfs();
  mountDir(vfs, 'std', '/std');
  mountDir(vfs, 'compiler_zx', '/compiler_zx');
  mountDir(vfs, 'lib', '/lib');
  let err = '';
  const h = createZynxHost({
    args: ['zynxc','build','--std-dir','/std','--target','wasm32-browser','--wasm-stack-size','16777216','--wasm-initial-memory','512','/compiler_zx/main.zx','-o','/out.wasm'],
    vfs,
    onStderr: (b) => err += dec.decode(b),
  });
  await h.instantiate(bin);
  const rc = h.run();
  if (rc !== 0) { console.error(err); process.exit(1); }
  return vfs.readFile('/out.wasm');
};
const gen2 = await runSelf(gen1);
const gen3 = await runSelf(gen2);
if (sha(gen2) !== sha(gen3)) { console.error('WASM fixed-point mismatch'); process.exit(1); }
console.log('  [PASS] zynxc.wasm fixed-point sha256=' + sha(gen2));
"
    fi
fi

echo ""
echo "ALL RUST-FREE SELF-HOSTED BOOTSTRAP CHECKS PASSED!"
