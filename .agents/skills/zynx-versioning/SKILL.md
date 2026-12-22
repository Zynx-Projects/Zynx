---
name: zynx-versioning
description: Check and enforce Zynx SemVer 2.0.0 versioning rules across manifests, tool sources, and docs. Use when adding features, fixing bugs, introducing breaking changes, bumping versions, or validating a user-supplied custom version string.
---

# Zynx Versioning (SemVer 2.0.0)

Authoritative rules live in [docs/release.md](../../../docs/release.md). Keep [REFERENCE.md](REFERENCE.md) open when checking edge cases.

## When to Trigger

1. **Before finishing a code change**: classify it (`major` / `minor` / `patch` / `none`).
   - If it triggers a bump, proactively remind the user: report current version, change classification, and recommended next version (note `0.y.z` SemVer §4 rule: breaking changes and features both bump `MINOR`).
2. **When the user specifies a custom version**: validate it with `check_version` and report any syntax, ordering, stage-naming, or change-mismatch issue with a concrete recommendation.
3. **When bumping version**: sync all 9 `*.zm` files, 8 compiler/tool source strings, and current version docs listed in `docs/release.md` §1.3 (leave historical `stage0` provenance and benchmark logs unchanged).

## Workflow

1. Run consistency check on the current tree:
   - Windows: `pwsh -NoProfile -File .agents/skills/zynx-versioning/scripts/check_version.ps1`
   - POSIX: `bash .agents/skills/zynx-versioning/scripts/check_version.sh`
2. Validate a proposed version against change type and release stage:
   - Windows: `pwsh -NoProfile -File .agents/skills/zynx-versioning/scripts/check_version.ps1 -Proposed <ver> -Change <major|minor|patch|none> -Stage <nightly|alpha|beta|rc|release>`
   - POSIX: `bash .agents/skills/zynx-versioning/scripts/check_version.sh --proposed <ver> --change <major|minor|patch|none> --stage <nightly|alpha|beta|rc|release>`
3. Fix every reported mismatch before committing a release bump; never put a leading `v` in `.zm` or tool version strings.
4. For advanced precedence rules and full file list, see [REFERENCE.md](REFERENCE.md).
