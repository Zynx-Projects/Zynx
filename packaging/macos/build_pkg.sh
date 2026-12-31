#!/usr/bin/env bash
# SPDX-License-Identifier: MIT OR Apache-2.0
# Build macOS ARM64 flat Distribution installer (.pkg) using pkgbuild + productbuild.
# Preserves Zynx's built-in SHA-256 ad-hoc Mach-O signatures untouched.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

VERSION=""
BIN_DIR="$REPO_ROOT/target/bootstrap-native"
STD_DIR="$REPO_ROOT/std"
OUT_DIR="$REPO_ROOT/target/installers"
PKG_ID="com.zynx-lang.toolchain"
HOMEPAGE="https://github.com/Zynx-Projects/Zynx"
TOOLS=(zynxc zxtest zxfmt zxdoc zxdb zxprof zxpkg)

while [ "$#" -gt 0 ]; do
    case "$1" in
        --version) VERSION="$2"; shift 2 ;;
        --bin-dir) BIN_DIR="$2"; shift 2 ;;
        --std-dir) STD_DIR="$2"; shift 2 ;;
        --out-dir) OUT_DIR="$2"; shift 2 ;;
        --identifier) PKG_ID="$2"; shift 2 ;;
        --homepage) HOMEPAGE="$2"; shift 2 ;;
        -h|--help)
            cat <<'EOF'
Usage: packaging/macos/build_pkg.sh [options]
  --version <ver>      SemVer version without leading 'v' (default: compiler_zx/zynx.zm)
  --bin-dir <dir>      Directory with the 7 Mach-O tool binaries
  --std-dir <dir>      Standard library directory
  --out-dir <dir>      Output directory (default: target/installers)
  --identifier <id>    Package identifier (default: com.zynx-lang.toolchain)
  --homepage <url>     Homepage URL (default: https://github.com/Zynx-Projects/Zynx)
EOF
            exit 0
            ;;
        *)
            echo "error: unknown option '$1'" >&2
            exit 2
            ;;
    esac
done

if [ "$(uname -s)" != "Darwin" ]; then
    echo "error: packaging/macos/build_pkg.sh must run on macOS (Darwin)" >&2
    exit 1
fi
for cmd in pkgbuild productbuild; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "error: required tool '$cmd' not found" >&2
        exit 1
    fi
done

if [ -z "$VERSION" ]; then
    VERSION="$(awk -F'"' '/version[[:space:]]+"/ { print $2; exit }' "$REPO_ROOT/compiler_zx/zynx.zm")"
fi
case "$VERSION" in
    v*) echo "error: version must not have leading 'v' (got '$VERSION')" >&2; exit 2 ;;
    "") echo "error: could not determine version" >&2; exit 2 ;;
esac
CORE_VERSION="${VERSION%%[-+]*}"
if ! printf '%s' "$CORE_VERSION" | grep -Eq '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'; then
    echo "error: invalid SemVer core version: '$CORE_VERSION' (from '$VERSION')" >&2
    exit 2
fi

for t in "${TOOLS[@]}"; do
    if [ ! -f "$BIN_DIR/$t" ]; then
        echo "error: missing tool binary: $BIN_DIR/$t" >&2
        exit 1
    fi
done
if [ ! -f "$STD_DIR/std.zm" ]; then
    echo "error: missing std/std.zm in $STD_DIR" >&2
    exit 1
fi
for f in bootstrap/bootstrap.lock README.md README.en.md LICENSE LICENSE-MIT LICENSE-APACHE; do
    if [ ! -f "$REPO_ROOT/$f" ]; then
        echo "error: missing required file: $REPO_ROOT/$f" >&2
        exit 1
    fi
done

mkdir -p "$OUT_DIR"
WORK="$OUT_DIR/.stage-macos-arm64"
ROOT="$WORK/root"
RES_DIR="$WORK/resources"
rm -rf "$WORK"
mkdir -p "$ROOT/usr/local/lib/zynx/bin" "$ROOT/usr/local/lib/zynx/std" "$ROOT/usr/local/bin" "$RES_DIR"

# Copy binaries untouched (do NOT strip or re-sign ad-hoc Mach-O binaries)
for t in "${TOOLS[@]}"; do
    install -m 0755 "$BIN_DIR/$t" "$ROOT/usr/local/lib/zynx/bin/$t"
    cat > "$ROOT/usr/local/bin/$t" <<EOF
#!/bin/sh
exec /usr/local/lib/zynx/bin/$t "\$@"
EOF
    chmod 0755 "$ROOT/usr/local/bin/$t"
done

install -m 0644 "$STD_DIR/std.zm" "$ROOT/usr/local/lib/zynx/std/std.zm"
if [ -d "$REPO_ROOT/web" ]; then
    mkdir -p "$ROOT/usr/local/lib/zynx/web/playground"
    install -m 0644 "$REPO_ROOT/web/zynx-host.mjs" "$ROOT/usr/local/lib/zynx/web/zynx-host.mjs"
    install -m 0644 "$REPO_ROOT/web/zynx-run.mjs" "$ROOT/usr/local/lib/zynx/web/zynx-run.mjs"
    for wf in index.html playground.mjs build-assets.mjs; do
        if [ -f "$REPO_ROOT/web/playground/$wf" ]; then
            install -m 0644 "$REPO_ROOT/web/playground/$wf" "$ROOT/usr/local/lib/zynx/web/playground/$wf"
        fi
    done
fi
for sub in "$STD_DIR"/*/; do
    [ -d "$sub" ] || continue
    sub_name="$(basename "$sub")"
    mkdir -p "$ROOT/usr/local/lib/zynx/std/$sub_name"
    for f in "$sub"/*.zx; do
        [ -f "$f" ] || continue
        install -m 0644 "$f" "$ROOT/usr/local/lib/zynx/std/$sub_name/$(basename "$f")"
    done
    if [ -f "$sub/mod.zm" ]; then
        install -m 0644 "$sub/mod.zm" "$ROOT/usr/local/lib/zynx/std/$sub_name/mod.zm"
    fi
done

install -m 0644 "$REPO_ROOT/bootstrap/bootstrap.lock" "$ROOT/usr/local/lib/zynx/bootstrap.lock"
install -m 0644 "$REPO_ROOT/README.md" "$ROOT/usr/local/lib/zynx/README.md"
install -m 0644 "$REPO_ROOT/README.en.md" "$ROOT/usr/local/lib/zynx/README.en.md"
install -m 0644 "$REPO_ROOT/LICENSE" "$ROOT/usr/local/lib/zynx/LICENSE"
install -m 0644 "$REPO_ROOT/LICENSE-MIT" "$ROOT/usr/local/lib/zynx/LICENSE-MIT"
install -m 0644 "$REPO_ROOT/LICENSE-APACHE" "$ROOT/usr/local/lib/zynx/LICENSE-APACHE"

cat > "$ROOT/usr/local/lib/zynx/uninstall.sh" <<EOF
#!/bin/sh
# SPDX-License-Identifier: MIT OR Apache-2.0
set -eu
if [ "\$(id -u)" -ne 0 ]; then
    echo "error: run with sudo: sudo /usr/local/lib/zynx/uninstall.sh" >&2
    exit 1
fi
for tool in zynxc zxtest zxfmt zxdoc zxdb zxprof zxpkg; do
    rm -f "/usr/local/bin/\$tool"
done
rm -rf /usr/local/lib/zynx
pkgutil --forget "$PKG_ID" >/dev/null 2>&1 || true
echo "Zynx uninstalled."
EOF
chmod 0755 "$ROOT/usr/local/lib/zynx/uninstall.sh"

render_template() {
    local src="$1"
    local dst="$2"
    sed \
        -e "s|@VERSION@|$VERSION|g" \
        -e "s|@CORE_VERSION@|$CORE_VERSION|g" \
        -e "s|@PKG_ID@|$PKG_ID|g" \
        -e "s|@HOMEPAGE@|$HOMEPAGE|g" \
        "$src" > "$dst"
}

render_template "$SCRIPT_DIR/Distribution.xml.in" "$WORK/Distribution.xml"
render_template "$SCRIPT_DIR/resources/welcome.html" "$RES_DIR/welcome.html"
render_template "$SCRIPT_DIR/resources/readme.html" "$RES_DIR/readme.html"
render_template "$SCRIPT_DIR/resources/conclusion.html" "$RES_DIR/conclusion.html"
cp "$REPO_ROOT/LICENSE" "$RES_DIR/license.txt"

COMP_PKG="$WORK/zynx-component.pkg"
UNSIGNED_PKG="$WORK/zynx-${VERSION}-macos-arm64-unsigned.pkg"
OUT_PKG="$OUT_DIR/zynx-${VERSION}-macos-arm64.pkg"

pkgbuild \
    --root "$ROOT" \
    --identifier "$PKG_ID" \
    --version "$CORE_VERSION" \
    --ownership recommended \
    --install-location "/" \
    "$COMP_PKG"

productbuild \
    --distribution "$WORK/Distribution.xml" \
    --resources "$RES_DIR" \
    --package-path "$WORK" \
    "$UNSIGNED_PKG"

if [ -n "${ZYNX_MAC_INSTALLER_SIGN_IDENTITY:-}" ]; then
    productsign --sign "$ZYNX_MAC_INSTALLER_SIGN_IDENTITY" "$UNSIGNED_PKG" "$OUT_PKG"
    if [ -n "${ZYNX_MAC_NOTARY_PROFILE:-}" ]; then
        xcrun notarytool submit "$OUT_PKG" --keychain-profile "$ZYNX_MAC_NOTARY_PROFILE" --wait
        xcrun stapler staple "$OUT_PKG"
    fi
else
    mv -f "$UNSIGNED_PKG" "$OUT_PKG"
fi

echo "Created macOS pkg installer: $OUT_PKG"
