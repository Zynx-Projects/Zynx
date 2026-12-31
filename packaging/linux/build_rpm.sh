#!/usr/bin/env bash
# SPDX-License-Identifier: MIT OR Apache-2.0
# Build RPM (.rpm) package for Zynx (x86_64/aarch64) without stripping static ELF64 binaries.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=packaging/linux/common.sh
source "$SCRIPT_DIR/common.sh"

VERSION=""
ARCH=""
RPM_RELEASE="1"
BIN_DIR="$REPO_ROOT/target/bootstrap-native"
STD_DIR="$REPO_ROOT/std"
OUT_DIR="$REPO_ROOT/target/installers"
HOMEPAGE="$ZYNX_DEFAULT_HOMEPAGE"

while [ "$#" -gt 0 ]; do
    case "$1" in
        --version) VERSION="$2"; shift 2 ;;
        --arch) ARCH="$2"; shift 2 ;;
        --release) RPM_RELEASE="$2"; shift 2 ;;
        --bin-dir) BIN_DIR="$2"; shift 2 ;;
        --std-dir) STD_DIR="$2"; shift 2 ;;
        --out-dir) OUT_DIR="$2"; shift 2 ;;
        --homepage) HOMEPAGE="$2"; shift 2 ;;
        -h|--help)
            cat <<'EOF'
Usage: packaging/linux/build_rpm.sh [options]
  --version <ver>      SemVer version without leading 'v' (default: compiler_zx/zynx.zm)
  --arch <arch>        Target architecture: x86_64|amd64 or aarch64|arm64 (default: host)
  --release <rel>      RPM Release number (default: 1)
  --bin-dir <dir>      Directory with the 7 static ELF64 tool binaries
  --std-dir <dir>      Standard library directory
  --out-dir <dir>      Output directory (default: target/installers)
  --homepage <url>     Homepage URL
EOF
            exit 0
            ;;
        *)
            echo "error: unknown option '$1'" >&2
            exit 2
            ;;
    esac
done

if ! command -v rpmbuild >/dev/null 2>&1; then
    echo "error: rpmbuild not found (install rpm on Debian/Ubuntu or rpm-build on Fedora/RHEL)" >&2
    exit 1
fi

RPM_ARCH="$(resolve_linux_arch "$ARCH")"

VERSION="$(resolve_zynx_version "$REPO_ROOT" "$VERSION")"
RPM_VERSION="$(to_pkg_version "$VERSION")"
verify_linux_inputs "$REPO_ROOT" "$BIN_DIR" "$STD_DIR" "$RPM_ARCH"

mkdir -p "$OUT_DIR"
OUT_ABS="$(cd "$OUT_DIR" && pwd)"
STAGE_ROOT="$OUT_ABS/.stage-rpm-root"
TOPDIR="$OUT_ABS/.rpmbuild"
rm -rf "$STAGE_ROOT" "$TOPDIR"
mkdir -p "$TOPDIR"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS}

stage_linux_payload "$STAGE_ROOT" "$BIN_DIR" "$STD_DIR" "$REPO_ROOT"

SPEC_FILE="$TOPDIR/SPECS/zynx.spec"
sed \
    -e "s|@RPM_VERSION@|$RPM_VERSION|g" \
    -e "s|@RPM_RELEASE@|$RPM_RELEASE|g" \
    -e "s|@RPM_ARCH@|$RPM_ARCH|g" \
    -e "s|@HOMEPAGE@|$HOMEPAGE|g" \
    -e "s|@STAGE_ROOT@|$STAGE_ROOT|g" \
    "$SCRIPT_DIR/rpm/zynx.spec.in" > "$SPEC_FILE"

rpmbuild -bb --define "_topdir $TOPDIR" --target "$RPM_ARCH" "$SPEC_FILE"

BUILT_RPM="$(find "$TOPDIR/RPMS" -type f -name '*.rpm' | head -n 1)"
if [ -z "$BUILT_RPM" ]; then
    echo "error: rpmbuild produced no .rpm file" >&2
    exit 1
fi
OUT_RPM="$OUT_ABS/zynx-${RPM_VERSION}-${RPM_RELEASE}.${RPM_ARCH}.rpm"
cp -f "$BUILT_RPM" "$OUT_RPM"

if [ -n "${ZYNX_RPM_GPG_NAME:-}" ] && command -v rpmsign >/dev/null 2>&1; then
    rpmsign --addsign --define "_gpg_name $ZYNX_RPM_GPG_NAME" "$OUT_RPM"
fi

echo "Created RPM package: $OUT_RPM"
