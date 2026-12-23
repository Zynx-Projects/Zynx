# Zynx Release Reference

Companion reference for `zynx-release`. Canonical policy: [docs/release.md](../../../docs/release.md).

## Archive & Installer Layout

For each release version `<VER>` (let `<PKG_VER>` be `<VER>` with pre-release `-` replaced by `~`):
- Native installers (7 tools + `std/` + `bootstrap.lock` + `README*` + `LICENSE*`):
  - Windows x64 (NSIS): `zynx-<VER>-windows-x64-setup.exe`
  - macOS ARM64 (`.pkg`): `zynx-<VER>-macos-arm64.pkg`
  - Linux x64 (Debian/Ubuntu): `zynx_<PKG_VER>_amd64.deb` (unstripped static ELF64)
  - Linux x64 (RPM): `zynx-<PKG_VER>-1.x86_64.rpm` (`AutoReqProv: no`, unstripped static ELF64)
- Full OS portable archives (7 tools + `std/` + `bootstrap.lock` + `README*` + `LICENSE*`):
  - `zynx-<VER>-windows-x64.zip`
  - `zynx-<VER>-linux-x64.tar.gz` (`0755` binaries, `0644` `std/*`)
  - `zynx-<VER>-macos-arm64.tar.gz` (`0755` binaries, `0644` `std/*`)
- Raw bootstrap anchor binaries: `stage0-zynxc-windows-x64.exe`, `stage0-zynxc-linux-x64`, `stage0-zynxc-macos-arm64`.
- Individual tool archives (optional): `<tool>-<VER>-<target>.{zip,tar.gz}` for `zynxc`, `zxtest`, `zxfmt`, `zxdoc`, `zxdb`, `zxprof`, `zxpkg`.
- Checksums: `SHA256SUMS.txt` covering all release assets.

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
