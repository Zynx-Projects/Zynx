#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

PROPOSED=""
CHANGE=""
STAGE=""

while [ $# -gt 0 ]; do
    case "$1" in
        --proposed) PROPOSED="${2:-}"; shift 2 ;;
        --change)   CHANGE="${2:-}"; shift 2 ;;
        --stage)    STAGE="${2:-}"; shift 2 ;;
        -h|--help)
            echo "Usage: check_version.sh [--proposed <ver>] [--change major|minor|patch|none] [--stage nightly|alpha|beta|rc|release]"
            exit 0
            ;;
        *)
            echo "[FAIL] unknown option: $1" >&2
            exit 2
            ;;
    esac
done

case "$CHANGE" in
    ""|major|minor|patch|none) ;;
    *) echo "[FAIL] invalid --change '$CHANGE'" >&2; exit 2 ;;
esac
case "$STAGE" in
    ""|nightly|alpha|beta|rc|release) ;;
    *) echo "[FAIL] invalid --stage '$STAGE'" >&2; exit 2 ;;
esac

SEMVER_RE='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-([0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*))?(\+([0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*))?$'

check_valid_semver() {
    local v="$1"
    if ! [[ "$v" =~ $SEMVER_RE ]]; then
        return 1
    fi
    local pre="${BASH_REMATCH[5]:-}"
    if [ -n "$pre" ]; then
        IFS='.' read -ra parts <<< "$pre"
        for p in "${parts[@]}"; do
            if [[ "$p" =~ ^0[0-9]+$ ]]; then
                return 1
            fi
        done
    fi
    return 0
}

cmp_semver() {
    local a="$1" b="$2"
    local a_core="${a%%+*}"; local a_pre=""
    [[ "$a_core" == *-* ]] && { a_pre="${a_core#*-}"; a_core="${a_core%%-*}"; }
    local b_core="${b%%+*}"; local b_pre=""
    [[ "$b_core" == *-* ]] && { b_pre="${b_core#*-}"; b_core="${b_core%%-*}"; }
    IFS='.' read -r amj amn apt <<< "$a_core"
    IFS='.' read -r bmj bmn bpt <<< "$b_core"
    if [ "$amj" -ne "$bmj" ]; then [ "$amj" -lt "$bmj" ] && echo -1 || echo 1; return; fi
    if [ "$amn" -ne "$bmn" ]; then [ "$amn" -lt "$bmn" ] && echo -1 || echo 1; return; fi
    if [ "$apt" -ne "$bpt" ]; then [ "$apt" -lt "$bpt" ] && echo -1 || echo 1; return; fi
    if [ -z "$a_pre" ] && [ -z "$b_pre" ]; then echo 0; return; fi
    if [ -z "$a_pre" ]; then echo 1; return; fi
    if [ -z "$b_pre" ]; then echo -1; return; fi
    IFS='.' read -ra ap <<< "$a_pre"
    IFS='.' read -ra bp <<< "$b_pre"
    local n="${#ap[@]}"
    [ "${#bp[@]}" -lt "$n" ] && n="${#bp[@]}"
    local i=0
    while [ "$i" -lt "$n" ]; do
        local pa="${ap[$i]}" pb="${bp[$i]}"
        if [[ "$pa" =~ ^[0-9]+$ ]] && [[ "$pb" =~ ^[0-9]+$ ]]; then
            if [ "$pa" -ne "$pb" ]; then [ "$pa" -lt "$pb" ] && echo -1 || echo 1; return; fi
        elif [[ "$pa" =~ ^[0-9]+$ ]]; then
            echo -1; return
        elif [[ "$pb" =~ ^[0-9]+$ ]]; then
            echo 1; return
        elif [ "$pa" != "$pb" ]; then
            [[ "$pa" < "$pb" ]] && echo -1 || echo 1; return
        fi
        i=$((i + 1))
    done
    if [ "${#ap[@]}" -eq "${#bp[@]}" ]; then echo 0
    elif [ "${#ap[@]}" -lt "${#bp[@]}" ]; then echo -1
    else echo 1; fi
}

ZM_FILES=(
    "compiler_zx/zynx.zm"
    "lib/zynx_syntax/zynx_syntax.zm"
    "std/std.zm"
    "tools/zxdb/zxdb.zm"
    "tools/zxdoc/zxdoc.zm"
    "tools/zxfmt/zxfmt.zm"
    "tools/zxpkg/zxpkg.zm"
    "tools/zxprof/zxprof.zm"
    "tools/zxtest/zxtest.zm"
)

VERS=()
COUNT=0
FAIL=0
for rel in "${ZM_FILES[@]}"; do
    v="$(sed -nE 's/.*version "([^"]+)";.*/\1/p' "$REPO_ROOT/$rel" | head -n1)"
    if [ -z "$v" ]; then
        echo "[FAIL] missing version declaration in $rel"
        FAIL=1
    else
        VERS+=("$v")
        COUNT=$((COUNT + 1))
    fi
done

for spec in \
    "compiler_zx/main.zx:zynxc" \
    "tools/zxdb/main.zx:zxdb" \
    "tools/zxdoc/main.zx:zxdoc" \
    "tools/zxfmt/main.zx:zxfmt" \
    "tools/zxpkg/main.zx:zxpkg" \
    "tools/zxprof/main.zx:zxprof" \
    "tools/zxtest/main.zx:zxtest"; do
    rel="${spec%%:*}"
    tool="${spec#*:}"
    while IFS= read -r v; do
        [ -n "$v" ] && { VERS+=("$v"); COUNT=$((COUNT + 1)); }
    done < <(grep -oE "${tool} [0-9][^ \"\\\\]*" "$REPO_ROOT/$rel" | awk '{print $2}' || true)
done

dv="$(sed -nE 's/.*dw_strtab_intern\("zynxc ([^"]+)"\).*/\1/p' "$REPO_ROOT/compiler_zx/native/dwarf.zx" | head -n1)"
if [ -n "$dv" ]; then VERS+=("$dv"); COUNT=$((COUNT + 1)); else echo "[FAIL] missing dwarf producer version"; FAIL=1; fi

CUR="${VERS[0]:-}"
for v in "${VERS[@]}"; do
    if [ "$v" != "$CUR" ]; then
        echo "[FAIL] version mismatch across manifests/sources: '$CUR' vs '$v'"
        FAIL=1
    fi
done

if ! check_valid_semver "$CUR"; then
    echo "[FAIL] current version '$CUR' is not valid SemVer 2.0.0"
    FAIL=1
fi

if [ -z "$PROPOSED" ]; then
    [ "$FAIL" -ne 0 ] && exit 1
    echo "[PASS] Version consistency verified: $CUR ($COUNT locations)"
    exit 0
fi

if ! check_valid_semver "$PROPOSED"; then
    if [[ "$PROPOSED" == v* ]]; then
        echo "[FAIL] Invalid SemVer '$PROPOSED': omit leading 'v' (try '${PROPOSED#v}')"
    else
        echo "[FAIL] Invalid SemVer 2.0.0 string: '$PROPOSED'"
    fi
    exit 1
fi

C_PRE="${PROPOSED%%+*}"
[[ "$C_PRE" == *-* ]] && P_PRE="${C_PRE#*-}" || P_PRE=""
CMP="$(cmp_semver "$PROPOSED" "$CUR")"
if [ "$CMP" -lt 0 ]; then
    echo "[FAIL] proposed version '$PROPOSED' is LOWER than current version '$CUR'"
    FAIL=1
elif [ "$CMP" -eq 0 ] && [ -n "$CHANGE" ] && [ "$CHANGE" != "none" ]; then
    echo "[FAIL] proposed version '$PROPOSED' equals current '$CUR' despite change '$CHANGE'"
    FAIL=1
fi

EFF_STAGE="$STAGE"
if [ -z "$EFF_STAGE" ] && [ -n "$P_PRE" ]; then
    case "$P_PRE" in
        nightly.*) EFF_STAGE="nightly" ;;
        alpha.*)   EFF_STAGE="alpha" ;;
        beta.*)    EFF_STAGE="beta" ;;
        rc.*)      EFF_STAGE="rc" ;;
    esac
fi

case "$EFF_STAGE" in
    release) [ -n "$P_PRE" ] && { echo "[FAIL] release stage must not have pre-release suffix"; FAIL=1; } ;;
    nightly)
        if ! [[ "$P_PRE" =~ ^nightly\.([0-9]{8})$ ]]; then
            echo "[FAIL] nightly stage must use '-nightly.YYYYMMDD' (UTC)"
            FAIL=1
        else
            ds="${BASH_REMATCH[1]}"
            yy=$((10#${ds:0:4})); mm=$((10#${ds:4:2})); dd=$((10#${ds:6:2}))
            max_d=31
            case "$mm" in
                4|6|9|11) max_d=30 ;;
                2)
                    if [ $((yy % 400)) -eq 0 ] || { [ $((yy % 4)) -eq 0 ] && [ $((yy % 100)) -ne 0 ]; }; then
                        max_d=29
                    else
                        max_d=28
                    fi
                    ;;
            esac
            if [ "$mm" -lt 1 ] || [ "$mm" -gt 12 ] || [ "$dd" -lt 1 ] || [ "$dd" -gt "$max_d" ]; then
                echo "[FAIL] invalid calendar date in nightly version: '$ds'"
                FAIL=1
            fi
        fi
        ;;
    alpha) [[ "$P_PRE" =~ ^alpha\.[1-9][0-9]*$ ]] || { echo "[FAIL] alpha stage must use '-alpha.N'"; FAIL=1; } ;;
    beta)  [[ "$P_PRE" =~ ^beta\.[1-9][0-9]*$ ]]  || { echo "[FAIL] beta stage must use '-beta.N'"; FAIL=1; } ;;
    rc)    [[ "$P_PRE" =~ ^rc\.[1-9][0-9]*$ ]]    || { echo "[FAIL] rc stage must use '-rc.N'"; FAIL=1; } ;;
esac

if [ "$EFF_STAGE" = "beta" ] && { [ "$CHANGE" = "minor" ] || [ "$CHANGE" = "major" ]; }; then
    echo "[WARN] Beta is Feature Freeze: '$CHANGE' features must wait for the next version line"
fi
if { [ "$EFF_STAGE" = "rc" ] || [ "$EFF_STAGE" = "release" ]; } && { [ "$CHANGE" = "minor" ] || [ "$CHANGE" = "major" ]; }; then
    echo "[WARN] $EFF_STAGE is Code Freeze: only blocker/security fixes allowed"
fi

CUR_CORE="${CUR%%+*}"; CUR_CORE="${CUR_CORE%%-*}"
IFS='.' read -r CMJ CMN CPT <<< "$CUR_CORE"
REC="$CUR"
if [ "$CHANGE" = "major" ]; then
    [ "$CMJ" -eq 0 ] && REC="0.$((CMN + 1)).0" || REC="$((CMJ + 1)).0.0"
elif [ "$CHANGE" = "minor" ]; then
    REC="$CMJ.$((CMN + 1)).0"
elif [ "$CHANGE" = "patch" ]; then
    REC="$CMJ.$CMN.$((CPT + 1))"
fi

PROP_CORE="${PROPOSED%%+*}"; PROP_CORE="${PROP_CORE%%-*}"
if [ -n "$CHANGE" ] && [ "$CHANGE" != "none" ]; then
    RCMP="$(cmp_semver "$PROP_CORE" "$REC")"
    if [ "$RCMP" -lt 0 ]; then
        echo "[WARN] change type '$CHANGE' (SemVer 2.0.0 §4) recommends at least '$REC' (got '$PROPOSED')"
    fi
fi

[ "$FAIL" -ne 0 ] && exit 1
echo "[PASS] Proposed version '$PROPOSED' is valid (current=$CUR, change=$CHANGE, stage=$STAGE, recommended_core=$REC)"
