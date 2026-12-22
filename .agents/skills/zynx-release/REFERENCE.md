# Zynx Release Reference

Companion reference for `zynx-release`. Canonical policy: [docs/release.md](../../../docs/release.md).

## Archive Layout

For each release version `<VER>`:
- Full OS archives (7 tools + `std/`):
  - `zynx-<VER>-windows-x64.zip`
  - `zynx-<VER>-linux-x64.tar.gz` (`0755` binaries, `0644` `std/*`)
  - `zynx-<VER>-macos-arm64.tar.gz` (`0755` binaries, `0644` `std/*`)
- Individual tool archives: `<tool>-<VER>-<target>.{zip,tar.gz}` for `zynxc`, `zxtest`, `zxfmt`, `zxdoc`, `zxdb`, `zxprof`, `zxpkg`.
- Checksums: `SHA256SUMS.txt` covering all archives.

## History-Free Release Branch (Orphan Branch)

To publish a release branch without prior development history (leaving `main` untouched):

```bash
git checkout --orphan release
git add -A
git commit -m "release: Zynx v<VER>"
git push -u origin release
git tag -a v<VER> -m "Zynx v<VER>"
git push origin v<VER>
```

Never force-push or squash `main` to hide history.

## RC -> Release Rule

- Diff between the final verified `vX.Y.Z-rc.N` tag and `vX.Y.Z` should contain **only** version string updates and release notes.
- If any functional/code fix is required during `RC`, cut `vX.Y.Z-rc.(N+1)` and repeat verification.
