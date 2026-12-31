#!/usr/bin/env bash
# SPDX-License-Identifier: MIT OR Apache-2.0
# Build Debian/Ubuntu (.deb) package for Zynx (amd64/arm64) without stripping static ELF64 binaries.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=packaging/linux/common.sh
source "$SCRIPT_DIR/common.sh"

VERSION=""
ARCH=""
BIN_DIR="$REPO_ROOT/target/bootstrap-native"
STD_DIR="$REPO_ROOT/std"
OUT_DIR="$REPO_ROOT/target/installers"
HOMEPAGE="$ZYNX_DEFAULT_HOMEPAGE"
MAINTAINER="$ZYNX_DEFAULT_MAINTAINER"

while [ "$#" -gt 0 ]; do
    case "$1" in
        --version) VERSION="$2"; shift 2 ;;
        --arch) ARCH="$2"; shift 2 ;;
        --bin-dir) BIN_DIR="$2"; shift 2 ;;
        --std-dir) STD_DIR="$2"; shift 2 ;;
        --out-dir) OUT_DIR="$2"; shift 2 ;;
        --homepage) HOMEPAGE="$2"; shift 2 ;;
        --maintainer) MAINTAINER="$2"; shift 2 ;;
        -h|--help)
            cat <<'EOF'
Usage: packaging/linux/build_deb.sh [options]
  --version <ver>      SemVer version without leading 'v' (default: compiler_zx/zynx.zm)
  --arch <arch>        Target architecture: amd64|x86_64 or arm64|aarch64 (default: host)
  --bin-dir <dir>      Directory with the 7 static ELF64 tool binaries
  --std-dir <dir>      Standard library directory
  --out-dir <dir>      Output directory (default: target/installers)
  --homepage <url>     Homepage URL
  --maintainer <str>   Maintainer name <email>
EOF
            exit 0
            ;;
        *)
            echo "error: unknown option '$1'" >&2
            exit 2
            ;;
    esac
done

if ! command -v dpkg-deb >/dev/null 2>&1; then
    echo "error: dpkg-deb not found" >&2
    exit 1
fi

NORM_ARCH="$(resolve_linux_arch "$ARCH")"
if [ "$NORM_ARCH" = "aarch64" ]; then DEB_ARCH="arm64"; else DEB_ARCH="amd64"; fi

VERSION="$(resolve_zynx_version "$REPO_ROOT" "$VERSION")"
DEB_VERSION="$(to_pkg_version "$VERSION")"
verify_linux_inputs "$REPO_ROOT" "$BIN_DIR" "$STD_DIR" "$NORM_ARCH"

mkdir -p "$OUT_DIR"
PKG_ROOT="$OUT_DIR/.stage-deb-$DEB_ARCH"
rm -rf "$PKG_ROOT"
mkdir -p "$PKG_ROOT/DEBIAN"

stage_linux_payload "$PKG_ROOT" "$BIN_DIR" "$STD_DIR" "$REPO_ROOT"

cat > "$PKG_ROOT/usr/share/doc/zynx/copyright" <<EOF
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: Zynx
Source: $HOMEPAGE
Comment: Programs compiled with zynxc, including any standard library code
 incorporated into them, are not subject to this license and may be
 distributed under any terms, without attribution.
 用 zynxc 编译出的程序（包括其中包含的标准库代码）不受本许可约束，
 可按任意条款分发，无需署名。

Files: *
Copyright: 2026 Zynx-Projects, CreationWong, and contributors
License: MIT or Apache-2.0
 Full texts are installed in:
  /usr/share/doc/zynx/LICENSE-MIT
  /usr/share/doc/zynx/LICENSE-APACHE
 Dual-license summary and compiler output clarification:
  /usr/share/doc/zynx/LICENSE
EOF
chmod 0644 "$PKG_ROOT/usr/share/doc/zynx/copyright"

INSTALLED_SIZE="$(du -sk "$PKG_ROOT/usr" | awk '{print $1}')"
sed \
    -e "s|@DEB_VERSION@|$DEB_VERSION|g" \
    -e "s|@DEB_ARCH@|$DEB_ARCH|g" \
    -e "s|@INSTALLED_SIZE@|$INSTALLED_SIZE|g" \
    -e "s|@MAINTAINER@|$MAINTAINER|g" \
    -e "s|@HOMEPAGE@|$HOMEPAGE|g" \
    "$SCRIPT_DIR/deb/control.in" > "$PKG_ROOT/DEBIAN/control"
chmod 0644 "$PKG_ROOT/DEBIAN/control"

(cd "$PKG_ROOT" && find usr -type f | LC_ALL=C sort | xargs md5sum) > "$PKG_ROOT/DEBIAN/md5sums"
chmod 0644 "$PKG_ROOT/DEBIAN/md5sums"

OUT_DEB="$OUT_DIR/zynx_${DEB_VERSION}_${DEB_ARCH}.deb"
dpkg-deb --root-owner-group --build "$PKG_ROOT" "$OUT_DEB"

if [ -n "${ZYNX_DEB_GPG_KEY:-}" ]; then
    echo "note: ZYNX_DEB_GPG_KEY is set; sign externally with dpkg-sig or debsigs as needed." >&2
fi

echo "Created Debian package: $OUT_DEB"
