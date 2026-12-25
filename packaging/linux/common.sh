#!/usr/bin/env bash
# SPDX-License-Identifier: MIT OR Apache-2.0
# Shared helpers for Linux .deb and .rpm packaging.

ZYNX_TOOLS=(zynxc zxtest zxfmt zxdoc zxdb zxprof zxpkg)
ZYNX_DEFAULT_HOMEPAGE="https://github.com/Zynx-Projects/Zynx"
ZYNX_DEFAULT_MAINTAINER="CreationWong <creationwong@outlook.com>"

resolve_zynx_version() {
    local repo_root="$1"
    local ver="${2:-}"
    if [ -z "$ver" ]; then
        ver="$(awk -F'"' '/version[[:space:]]+"/ { print $2; exit }' "$repo_root/compiler_zx/zynx.zm")"
    fi
    case "$ver" in
        v*) echo "error: version must not have leading 'v' (got '$ver')" >&2; exit 2 ;;
        "") echo "error: could not determine version" >&2; exit 2 ;;
    esac
    if ! printf '%s' "$ver" | grep -Eq '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?(\+[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$'; then
        echo "error: invalid SemVer 2.0.0 version: '$ver'" >&2
        exit 2
    fi
    printf '%s' "$ver"
}

to_pkg_version() {
    # Debian and RPM sort '-' higher than release; replace first pre-release '-' with '~'.
    local ver="$1"
    local no_build="${ver%%+*}"
    if [ "$no_build" != "${no_build#*-}" ]; then
        printf '%s~%s' "${no_build%%-*}" "${no_build#*-}"
    else
        printf '%s' "$no_build"
    fi
}

verify_elf64_x64() {
    local path="$1"
    local header
    header="$(od -An -tx1 -N5 "$path" | tr -d ' \n')"
    if [ "$header" != "7f454c4602" ]; then
        echo "error: expected ELF64 binary at $path (got header '$header')" >&2
        exit 1
    fi
}

verify_linux_inputs() {
    local repo_root="$1"
    local bin_dir="$2"
    local std_dir="$3"
    local t f
    for t in "${ZYNX_TOOLS[@]}"; do
        if [ ! -f "$bin_dir/$t" ]; then
            echo "error: missing tool binary: $bin_dir/$t" >&2
            exit 1
        fi
        verify_elf64_x64 "$bin_dir/$t"
    done
    if [ ! -f "$std_dir/std.zm" ]; then
        echo "error: missing std/std.zm in $std_dir" >&2
        exit 1
    fi
    for f in bootstrap/bootstrap.lock README.md README.en.md LICENSE LICENSE-MIT LICENSE-APACHE; do
        if [ ! -f "$repo_root/$f" ]; then
            echo "error: missing required file: $repo_root/$f" >&2
            exit 1
        fi
    done
}

stage_linux_payload() {
    local root="$1"
    local bin_dir="$2"
    local std_dir="$3"
    local repo_root="$4"
    local t f

    mkdir -p "$root/usr/lib/zynx/bin" "$root/usr/lib/zynx/std" "$root/usr/bin" "$root/usr/share/doc/zynx"

    # Preserve exact static ELF64 bytes; NEVER strip.
    for t in "${ZYNX_TOOLS[@]}"; do
        install -m 0755 "$bin_dir/$t" "$root/usr/lib/zynx/bin/$t"
        cat > "$root/usr/bin/$t" <<EOF
#!/bin/sh
exec /usr/lib/zynx/bin/$t "\$@"
EOF
        chmod 0755 "$root/usr/bin/$t"
    done

    for f in "$std_dir"/*.zx "$std_dir/std.zm"; do
        install -m 0644 "$f" "$root/usr/lib/zynx/std/$(basename "$f")"
    done

    install -m 0644 "$repo_root/bootstrap/bootstrap.lock" "$root/usr/share/doc/zynx/bootstrap.lock"
    install -m 0644 "$repo_root/README.md" "$root/usr/share/doc/zynx/README.md"
    install -m 0644 "$repo_root/README.en.md" "$root/usr/share/doc/zynx/README.en.md"
    install -m 0644 "$repo_root/LICENSE" "$root/usr/share/doc/zynx/LICENSE"
    install -m 0644 "$repo_root/LICENSE-MIT" "$root/usr/share/doc/zynx/LICENSE-MIT"
    install -m 0644 "$repo_root/LICENSE-APACHE" "$root/usr/share/doc/zynx/LICENSE-APACHE"
}
