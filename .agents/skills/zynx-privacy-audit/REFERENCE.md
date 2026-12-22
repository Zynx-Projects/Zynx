# Zynx Privacy Audit Reference

Companion reference for [SKILL.md](SKILL.md).

## Scan Categories & Severity

| Category | Severity | What it detects | Preferred remediation |
| --- | --- | --- | --- |
| `internal-domain` | `HIGH` | URLs targeting `.local`, `.internal`, `.lan`, `.corp`, `.home.arpa`, plus any hostnames supplied via `-BlockDomains` / `--block-domains` / `ZYNX_PRIVACY_BLOCK_DOMAINS` | Remove the link, mention the archive/project name in plain text, or read from an environment variable |
| `secret` | `HIGH` | Private key blocks, token prefixes (`ghp_`, `github_pat_`, `gho_`, `glpat-`, `AKIA`, `xox*`, `sk-*`), hardcoded password/secret assignments (`password=`, `passwd=`, `密码:`) | Remove immediately, rotate compromised credentials, use environment variables |
| `local-path` | `HIGH` | Absolute user home directories (`C:\Users\<real>`, `/Users/<real>`, `/home/<real>`) excluding placeholders (`<user>`, `user`, `example`, `runner`, `alice`, `bob`) | Use repo-relative paths, `$HOME`/`%USERPROFILE%`, or `<user>` |
| `sensitive-file` | `HIGH` | `.env` (except `.env.example`), `*.pem`, `*.key`, `*.pfx`, `*.p12`, `id_rsa`, `id_ed25519`, `*.kdbx`, `credentials*` | Delete from working tree, add to `.gitignore`, rotate if committed |
| `private-ip` | `WARN` | RFC1918 IPv4 addresses (`192.168.x.x`, `10.x.x.x`, `172.16-31.x.x`); excludes loopback `127.0.0.1` and `0.0.0.0` | Replace with RFC 5737 documentation IPs (`192.0.2.x`) or `<host>` |
| `email` | `WARN` | Email-like strings excluding `users.noreply.github.com`, `example.com`, `example.org`, `example.net` | Replace with placeholders or remove if personal |
| `git-meta` | `HIGH`/`WARN` | Blocked/internal domains in `git remote -v` (`HIGH`); non-noreply `git config user.email` (`WARN`) | Update remote URL; set local GitHub noreply author email before committing |

## Exclusions

- `.git/` and `target/` directories are skipped.
- Binary files (containing NUL bytes in first 8 KiB) are skipped for text regexes, though their filenames are still checked under `sensitive-file`.
- The scanner's own rule definitions (`scripts/check_privacy.ps1`, `scripts/check_privacy.sh`, and this `REFERENCE.md`) are skipped from content regex matching to prevent self-triggering.
- Public repository metadata strings such as `users.noreply.github.com` and `example.com` are allowlisted.

## Public Repository Git Hygiene

Before making your first commit in a public repository such as `Zynx-Github`, never hardcode private forge hostnames in the public repo itself. Pass them at scan time instead:

```bash
ZYNX_PRIVACY_BLOCK_DOMAINS="git.private.example" \
  bash .agents/skills/zynx-privacy-audit/scripts/check_privacy.sh --strict

git config --local user.name "YourPublicHandle"
git config --local user.email "<id>+<username>@users.noreply.github.com"
```

Keep GitHub's "Keep my email addresses private" setting enabled and confirm `check_privacy.{ps1,sh}` passes with zero `HIGH` findings (ideally zero `WARN` findings with `--strict`).
