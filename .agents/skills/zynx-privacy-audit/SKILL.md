---
name: zynx-privacy-audit
description: Scan the repository for privacy leaks, private/self-hosted infrastructure URLs, hardcoded credentials, local user paths, private IPs, personal emails, and sensitive files before publishing or committing. Use when preparing public GitHub syncs, reviewing PRs/docs, checking for internal host leaks, or auditing git remotes and commit author metadata.
---

# Zynx Privacy Audit

Run this check before committing, tagging, or pushing to public repositories (such as GitHub). Rule definitions, severity policy, and remediation guidance live in [REFERENCE.md](REFERENCE.md).

## Commands

### Windows (`pwsh`)

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .agents\skills\zynx-privacy-audit\scripts\check_privacy.ps1
# Treat WARN findings as failures too, and optionally block extra private domains:
pwsh -NoProfile -ExecutionPolicy Bypass -File .agents\skills\zynx-privacy-audit\scripts\check_privacy.ps1 -Strict -BlockDomains "internal.example,git.private.example"
```

### Linux / macOS / Git Bash (`bash`)

```bash
bash .agents/skills/zynx-privacy-audit/scripts/check_privacy.sh
# Treat WARN findings as failures too, and optionally block extra private domains:
bash .agents/skills/zynx-privacy-audit/scripts/check_privacy.sh --strict --block-domains "internal.example,git.private.example"
```

You can also pass blocked private domains via the `ZYNX_PRIVACY_BLOCK_DOMAINS` environment variable (comma-separated) so private hostnames never need to be stored in the public repository.

## Workflow

1. Run `check_privacy.{ps1,sh}` across the repository (skips `.git/`, `target/`, and scanner definition files).
2. Fix every **`HIGH`** finding before pushing:
   - Remove or replace private forge/internal URLs (`.local`, `.internal`, `.lan`, `.corp`, `.home.arpa`, or any `-BlockDomains` match).
   - Scrub hardcoded passwords, API tokens, private keys, and sensitive files (`.env`, `*.pem`, `*.key`).
   - Replace local home paths (`C:\Users\<name>`, `/home/<name>`, `/Users/<name>`) with relative paths or generic placeholders.
3. Review every **`WARN`** finding:
   - Replace RFC1918 private IPs (`192.168.x.x`, `10.x.x.x`, `172.16-31.x.x`) with `127.0.0.1` or RFC 5737 doc IPs (`192.0.2.x`, `198.51.100.x`, `203.0.113.x`).
   - Replace personal emails with placeholders (`example.com`) or GitHub noreply addresses (`<id>+<user>@users.noreply.github.com`) for commits (`git config --local user.email ...`).
4. Re-run with `-Strict` / `--strict` before publishing a release snapshot.
