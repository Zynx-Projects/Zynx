# SPDX-License-Identifier: MIT OR Apache-2.0
param(
    [string]$Version = "",
    [string]$BinDir = "target/bootstrap-native",
    [string]$StdDir = "std",
    [string]$OutDir = "target/installers",
    [string]$Publisher = "Zynx-Projects",
    [string]$Homepage = "https://github.com/Zynx-Projects/Zynx",
    [string]$MakensisPath = "",
    [switch]$SkipSign
)

$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$Tools = @("zynxc", "zxtest", "zxfmt", "zxdoc", "zxdb", "zxprof", "zxpkg")

if (-not $Version) {
    $zm = Get-Content (Join-Path $RepoRoot "compiler_zx/zynx.zm") -Raw -Encoding UTF8
    if ($zm -match 'version\s+"([^"]+)"\s*;') {
        $Version = $Matches[1]
    } else {
        throw "Could not determine version from compiler_zx/zynx.zm"
    }
}

if ($Version -match '^v') {
    throw "Version must not include leading 'v' (got '$Version')"
}
if ($Version -notmatch '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$') {
    throw "Invalid SemVer 2.0.0 version: '$Version'"
}
$VersionMajor = $Matches[1]
$VersionMinor = $Matches[2]
$VersionPatch = $Matches[3]
$ViProductVersion = "$VersionMajor.$VersionMinor.$VersionPatch.0"
$InstallDate = (Get-Date).ToUniversalTime().ToString("yyyyMMdd")

if (-not $MakensisPath) {
    $cmd = Get-Command "makensis.exe" -ErrorAction SilentlyContinue
    if ($cmd) {
        $MakensisPath = $cmd.Source
    } elseif (Test-Path "C:\Program Files (x86)\NSIS\makensis.exe") {
        $MakensisPath = "C:\Program Files (x86)\NSIS\makensis.exe"
    } elseif (Test-Path "C:\Program Files\NSIS\makensis.exe") {
        $MakensisPath = "C:\Program Files\NSIS\makensis.exe"
    } else {
        throw "makensis.exe not found on PATH or standard NSIS install directories."
    }
}

$BinPath = if ([System.IO.Path]::IsPathRooted($BinDir)) { $BinDir } else { Join-Path $RepoRoot $BinDir }
$StdPath = if ([System.IO.Path]::IsPathRooted($StdDir)) { $StdDir } else { Join-Path $RepoRoot $StdDir }
$OutPath = if ([System.IO.Path]::IsPathRooted($OutDir)) { $OutDir } else { Join-Path $RepoRoot $OutDir }

foreach ($t in $Tools) {
    $exe = Join-Path $BinPath "$t.exe"
    if (-not (Test-Path $exe)) {
        throw "Missing tool binary: $exe"
    }
}
if (-not (Test-Path (Join-Path $StdPath "std.zm"))) {
    throw "Missing std/std.zm in $StdPath"
}
foreach ($f in @("bootstrap/bootstrap.lock", "CHANGELOG.md", "README.md", "README.en.md", "LICENSE", "LICENSE-MIT", "LICENSE-APACHE")) {
    $p = Join-Path $RepoRoot $f
    if (-not (Test-Path $p)) {
        throw "Missing required file: $p"
    }
}
$DocsPath = Join-Path $RepoRoot "docs"
$DocFiles = @(Get-ChildItem -Path $DocsPath -File -Filter "*.md" -ErrorAction Stop)
if ($DocFiles.Count -eq 0) {
    throw "No documentation markdown files found in $DocsPath"
}

$StageDir = Join-Path $OutPath ".stage-windows-x64"
Remove-Item -Recurse -Force $StageDir -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path (Join-Path $StageDir "bin"), (Join-Path $StageDir "std"), (Join-Path $StageDir "docs") | Out-Null

foreach ($t in $Tools) {
    Copy-Item -Force (Join-Path $BinPath "$t.exe") (Join-Path $StageDir "bin\$t.exe")
}
Copy-Item -Force (Join-Path $StdPath "std.zm") (Join-Path $StageDir "std\")
$WebSrc = Join-Path $RepoRoot "web"
if (Test-Path $WebSrc) {
    $WebDst = Join-Path $StageDir "web"
    New-Item -ItemType Directory -Force -Path (Join-Path $WebDst "playground") | Out-Null
    Copy-Item -Force (Join-Path $WebSrc "zynx-host.mjs") $WebDst
    Copy-Item -Force (Join-Path $WebSrc "zynx-run.mjs") $WebDst
    foreach ($wf in @("index.html", "playground.mjs", "build-assets.mjs")) {
        $wp = Join-Path (Join-Path $WebSrc "playground") $wf
        if (Test-Path $wp) { Copy-Item -Force $wp (Join-Path $WebDst "playground") }
    }
}
Get-ChildItem -Path $StdPath -Directory | ForEach-Object {
    $dstSub = Join-Path (Join-Path $StageDir "std") $_.Name
    New-Item -ItemType Directory -Force -Path $dstSub | Out-Null
    Copy-Item -Force (Join-Path $_.FullName "*.zx") $dstSub
    $modZm = Join-Path $_.FullName "mod.zm"
    if (Test-Path $modZm) {
        Copy-Item -Force $modZm $dstSub
    }
}
foreach ($df in $DocFiles) {
    Copy-Item -Force $df.FullName (Join-Path $StageDir "docs\$($df.Name)")
}
Copy-Item -Force (Join-Path $RepoRoot "bootstrap/bootstrap.lock") (Join-Path $StageDir "bootstrap.lock")
Copy-Item -Force (Join-Path $RepoRoot "CHANGELOG.md") (Join-Path $StageDir "CHANGELOG.md")
Copy-Item -Force (Join-Path $RepoRoot "README.md") (Join-Path $StageDir "README.md")
Copy-Item -Force (Join-Path $RepoRoot "README.en.md") (Join-Path $StageDir "README.en.md")
Copy-Item -Force (Join-Path $RepoRoot "LICENSE") (Join-Path $StageDir "LICENSE")
Copy-Item -Force (Join-Path $RepoRoot "LICENSE-MIT") (Join-Path $StageDir "LICENSE-MIT")
Copy-Item -Force (Join-Path $RepoRoot "LICENSE-APACHE") (Join-Path $StageDir "LICENSE-APACHE")
Copy-Item -Force (Join-Path $PSScriptRoot "update_env.ps1") (Join-Path $StageDir "update_env.ps1")

$OutFile = Join-Path $OutPath "zynx-$Version-windows-x64-setup.exe"
$NsiFile = Join-Path $PSScriptRoot "zynx.nsi"
$LicenseFile = Join-Path $StageDir "LICENSE"

$nsiArgs = @(
    "/V3",
    "/INPUTCHARSET", "UTF8",
    "/DVERSION=$Version",
    "/DVERSION_MAJOR=$VersionMajor",
    "/DVERSION_MINOR=$VersionMinor",
    "/DVERSION_PATCH=$VersionPatch",
    "/DINSTALL_DATE=$InstallDate",
    "/DVIPRODUCTVERSION=$ViProductVersion",
    "/DPUBLISHER=$Publisher",
    "/DHOMEPAGE=$Homepage",
    "/DSTAGEDIR=$StageDir",
    "/DLICENSEFILE=$LicenseFile",
    "/DOUTFILE=$OutFile"
)
if (-not $SkipSign -and $env:ZYNX_NSIS_SIGN_CMD) {
    $nsiArgs += "/DSIGN_CMD=$($env:ZYNX_NSIS_SIGN_CMD)"
}
$nsiArgs += $NsiFile

Write-Host "Building NSIS installer with $MakensisPath..."
& $MakensisPath @nsiArgs
if ($LASTEXITCODE -ne 0) {
    throw "makensis failed with exit code $LASTEXITCODE"
}

if (-not $SkipSign -and $env:ZYNX_WIN_SIGN_PFX) {
    $signtool = Get-Command "signtool.exe" -ErrorAction SilentlyContinue
    if (-not $signtool) {
        throw "ZYNX_WIN_SIGN_PFX is set, but signtool.exe was not found on PATH."
    }
    $ts = if ($env:ZYNX_WIN_SIGN_TIMESTAMP) { $env:ZYNX_WIN_SIGN_TIMESTAMP } else { "http://timestamp.digicert.com" }
    $signArgs = @("sign", "/fd", "SHA256", "/tr", $ts, "/td", "SHA256", "/f", $env:ZYNX_WIN_SIGN_PFX)
    if ($env:ZYNX_WIN_SIGN_PASSWORD) {
        $signArgs += @("/p", $env:ZYNX_WIN_SIGN_PASSWORD)
    }
    $signArgs += $OutFile
    & $signtool.Source @signArgs
    if ($LASTEXITCODE -ne 0) {
        throw "signtool failed with exit code $LASTEXITCODE"
    }
}

Write-Host "Created NSIS installer: $OutFile"
