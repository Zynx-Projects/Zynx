param(
    [string]$Stage0 = $env:ZYNX_STAGE0,
    [switch]$SkipStage0Hash,
    [switch]$PublishStage0,
    [switch]$WithWasm
)

# SPDX-License-Identifier: MIT OR Apache-2.0
# Rust-free, zero-C-compiler self-hosted bootstrap:
#   bootstrap/stage0/zynxc-<target>(.exe) (verified against bootstrap/bootstrap.lock)
#     -> zynxc_1
#     -> zynxc_2
#     -> zynxc_3  (must be byte-for-byte identical to zynxc_2)
#     -> target/bootstrap-native/zynxc(.exe) (published only after all checks pass)
#
# `PATH` is cleared for every compiler invocation so no `cc`/`gcc`/`clang`/`cargo` is used.

$ErrorActionPreference = "Stop"
$env:ZYNX_NO_SYSTEM_PKGS = "1"
$env:ZYNX_NO_PRELUDE = "1"

$RepoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $RepoRoot

try {
    $OutRoot = Join-Path $RepoRoot "target/bootstrap-native"
    $Stage1Dir = Join-Path $OutRoot "stage1"
    $Stage2Dir = Join-Path $OutRoot "stage2"
    $Stage3Dir = Join-Path $OutRoot "stage3"
    $VerifyDir = Join-Path $OutRoot "verify"
    $LockFile = Join-Path $RepoRoot "bootstrap/bootstrap.lock"

    foreach ($dir in @($Stage1Dir, $Stage2Dir, $Stage3Dir, $VerifyDir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }

    $HostIsWin = [System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform(
        [System.Runtime.InteropServices.OSPlatform]::Windows)
    $HostIsMac = [System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform(
        [System.Runtime.InteropServices.OSPlatform]::OSX)
    $HostIsLinux = [System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform(
        [System.Runtime.InteropServices.OSPlatform]::Linux)
    $HostArch = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture
    $ProcArch = [System.Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture

    if ($HostIsWin -and $HostArch -eq [System.Runtime.InteropServices.Architecture]::X64 -and [IntPtr]::Size -eq 8) {
        $Target = "windows-x64"
    } elseif ($HostIsWin -and ($HostArch -eq [System.Runtime.InteropServices.Architecture]::X86 -or $ProcArch -eq [System.Runtime.InteropServices.Architecture]::X86)) {
        $Target = "windows-x86"
    } elseif ($HostIsWin -and ($HostArch -eq [System.Runtime.InteropServices.Architecture]::Arm -or $ProcArch -eq [System.Runtime.InteropServices.Architecture]::Arm)) {
        $Target = "windows-arm"
    } elseif ($HostIsMac -and $HostArch -eq [System.Runtime.InteropServices.Architecture]::Arm64) {
        $Target = "macos-arm64"
    } elseif ($HostIsLinux -and $HostArch -eq [System.Runtime.InteropServices.Architecture]::X64) {
        $Target = "linux-x64"
    } elseif ($HostIsLinux -and $HostArch -eq [System.Runtime.InteropServices.Architecture]::Arm64) {
        $Target = "linux-arm64"
    } elseif ($HostIsLinux -and $HostArch -eq [System.Runtime.InteropServices.Architecture]::X86) {
        $Target = "linux-x86"
    } elseif ($HostIsLinux -and $HostArch -eq [System.Runtime.InteropServices.Architecture]::Arm) {
        $Target = "linux-arm"
    } else {
        throw "unsupported host: OS=$($PSVersionTable.OS), arch=$HostArch, proc=$ProcArch; supported: Windows x64/x86/ARM, Linux x64/ARM64/x86/ARM, macOS ARM64"
    }
    $Is32BitTarget = ($Target -eq "windows-x86" -or $Target -eq "windows-arm" -or $Target -eq "linux-x86" -or $Target -eq "linux-arm")

    $ExeSuffix = if ($HostIsWin) { ".exe" } else { "" }
    $Source = Join-Path $RepoRoot "compiler_zx/zynx.zm"
    $StdDir = Join-Path $RepoRoot "std"

    function Get-LockValue {
        param([string]$Key)
        if (-not (Test-Path $LockFile)) {
            return $null
        }
        foreach ($line in (Get-Content -Path $LockFile)) {
            $trimmed = $line.Trim()
            if (-not $trimmed -or $trimmed.StartsWith("#")) { continue }
            $parts = $trimmed.Split("=", 2)
            if ($parts.Length -eq 2 -and $parts[0].Trim() -eq $Key) {
                return $parts[1].Trim()
            }
        }
        return $null
    }

    $ExpectedHash = Get-LockValue -Key $Target
    $Stage0Version = Get-LockValue -Key "stage0_version"
    if (-not $Stage0Version) {
        throw "missing 'stage0_version' in $LockFile"
    }

    $DefaultStage0 = Join-Path $RepoRoot "bootstrap/stage0/zynxc-$Target$ExeSuffix"
    $FallbackStage0 = Join-Path $RepoRoot "bootstrap/stage0/zynxc$ExeSuffix"

    if ($Stage0) {
        $Stage0Exe = $Stage0
    } elseif (Test-Path $DefaultStage0) {
        $Stage0Exe = $DefaultStage0
    } elseif (Test-Path $FallbackStage0) {
        $Stage0Exe = $FallbackStage0
    } else {
        $Stage0Exe = $DefaultStage0
        $DownloadUrl = if ($env:ZYNX_STAGE0_URL) {
            $env:ZYNX_STAGE0_URL
        } elseif ($env:ZYNX_STAGE0_BASE_URL) {
            "$($env:ZYNX_STAGE0_BASE_URL.TrimEnd('/'))/zynxc-$Target$ExeSuffix"
        } else {
            $null
        }
        if ($DownloadUrl) {
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Stage0Exe) | Out-Null
            Write-Host "[0/5] Downloading stage0 ($Target) from $DownloadUrl..."
            Invoke-WebRequest -Uri $DownloadUrl -OutFile $Stage0Exe
        }
    }

    if (-not (Test-Path $Stage0Exe)) {
        if ($Is32BitTarget) {
            throw "32-bit stage0 compiler not found: $Stage0Exe. The 32-bit anchor targets v0.7.0-alpha.2 (no pre-verified 32-bit hash is pinned in bootstrap/bootstrap.lock yet). Cross-compile from a 64-bit host via 'zynxc build --std-dir std --target $Target compiler_zx/zynx.zm -o $Stage0Exe', then run with -Stage0 $Stage0Exe -SkipStage0Hash (see bootstrap/README.md)."
        }
        throw "stage0 compiler not found: $Stage0Exe. Download stage0-zynxc-$Target$ExeSuffix from release artifacts into bootstrap/stage0/, or pass -Stage0 <path> / set ZYNX_STAGE0 (for archived Rust seed comparison, use scripts/ddc_check.sh with Zynx-Seed)."
    }

    function Get-StdTreeHash {
        $items = @()
        Get-ChildItem -Path $StdDir -File | Where-Object { $_.Name -like "*.zx" -or $_.Name -eq "std.zm" } | ForEach-Object {
            $items += [pscustomobject]@{ Rel = $_.Name; Full = $_.FullName }
        }
        Get-ChildItem -Path $StdDir -Directory | ForEach-Object {
            $sub = $_.Name
            Get-ChildItem -Path $_.FullName -File | Where-Object { $_.Name -like "*.zx" -or $_.Name -eq "std.zm" -or $_.Name -eq "mod.zm" } | ForEach-Object {
                $items += [pscustomobject]@{ Rel = "$sub/$($_.Name)"; Full = $_.FullName }
            }
        }
        [string[]]$rels = $items | ForEach-Object { $_.Rel }
        [Array]::Sort($rels, [System.StringComparer]::Ordinal)
        $byRel = @{}
        foreach ($it in $items) { $byRel[$it.Rel] = $it.Full }
        $manifest = ""
        foreach ($rel in $rels) {
            $h = (Get-FileHash -Algorithm SHA256 -Path $byRel[$rel]).Hash.ToLowerInvariant()
            $manifest += "$h  $rel`n"
        }
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($manifest)
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try {
            return ([System.BitConverter]::ToString($sha.ComputeHash($bytes))).Replace("-", "").ToLowerInvariant()
        } finally {
            $sha.Dispose()
        }
    }

    Write-Host "[0/5] Verifying stage0 ($Target, lock v$Stage0Version)..."
    $ActualStage0Hash = (Get-FileHash -Algorithm SHA256 -Path $Stage0Exe).Hash.ToLowerInvariant()
    Write-Host "  stage0 binary : $Stage0Exe"
    Write-Host "  stage0 sha256 : $ActualStage0Hash"
    if (-not $SkipStage0Hash) {
        if (-not $ExpectedHash) {
            if ($Is32BitTarget) {
                throw "missing '$Target' checksum in $LockFile. The 32-bit stage0 anchor is v0.7.0-alpha.2 and is not pinned in bootstrap.lock until verified on a 32-bit host/CI runner; pass -SkipStage0Hash when verifying locally (see bootstrap/README.md)."
            }
            throw "missing '$Target' checksum in $LockFile"
        }
        if ($ActualStage0Hash -ne $ExpectedHash.ToLowerInvariant()) {
            throw "stage0 SHA-256 mismatch against $LockFile (expected=$ExpectedHash, actual=$ActualStage0Hash)"
        }
        Write-Host "  STAGE0 LOCK VERIFIED"
        $ExpectedStdHash = Get-LockValue -Key "std_hash"
        if ($ExpectedStdHash) {
            $ActualStdHash = Get-StdTreeHash
            Write-Host "  std/ sha256   : $ActualStdHash"
            if ($ActualStdHash -ne $ExpectedStdHash.ToLowerInvariant()) {
                throw "std/ tree SHA-256 mismatch against $LockFile (expected=$ExpectedStdHash, actual=$ActualStdHash). Pass -SkipStage0Hash to bypass during local std/ development."
            }
            Write-Host "  STD TREE LOCK VERIFIED"
        }
    } else {
        Write-Host "  [WARN] stage0 checksum verification skipped (-SkipStage0Hash)"
    }

    $SavedPath = $env:PATH
    $env:PATH = ""

    function Invoke-NativeStage {
        param(
            [string]$Compiler,
            [string]$Output,
            [string]$Label,
            [string]$OptFlag = "",
            [switch]$Reproducible
        )
        Write-Host "[$Label] $Compiler -> $Output"
        $ArgsList = @("build")
        if ($OptFlag) { $ArgsList += $OptFlag }
        if ($Reproducible) { $ArgsList += "--reproducible" }
        $ArgsList += @("--std-dir", $StdDir, "--target", $Target, $Source, "-o", $Output)
        & $Compiler @ArgsList
        if ($LASTEXITCODE -ne 0) {
            throw "$Label failed with exit code $LASTEXITCODE"
        }
        if (-not (Test-Path $Output)) {
            throw "$Label produced no output binary"
        }
    }

    try {
        $Stage1Exe = Join-Path $Stage1Dir "zynxc_1$ExeSuffix"
        $Stage2Exe = Join-Path $Stage2Dir "zynxc_2$ExeSuffix"
        $Stage3Exe = Join-Path $Stage3Dir "zynxc_3$ExeSuffix"
        $FinalExe = Join-Path $OutRoot "zynxc$ExeSuffix"

        Invoke-NativeStage -Compiler $Stage0Exe -Output $Stage1Exe -Label "1/5 stage0 -> zynxc_1"
        Invoke-NativeStage -Compiler $Stage1Exe -Output $Stage2Exe -Label "2/5 zynxc_1 -> zynxc_2" -OptFlag "-O2" -Reproducible
        Invoke-NativeStage -Compiler $Stage2Exe -Output $Stage3Exe -Label "3/5 zynxc_2 -> zynxc_3" -OptFlag "-O2" -Reproducible

        Write-Host "[4/5] Verifying SHA-256 fixed point (stage2 == stage3)..."
        $Hash2 = (Get-FileHash -Algorithm SHA256 -Path $Stage2Exe).Hash.ToLowerInvariant()
        $Hash3 = (Get-FileHash -Algorithm SHA256 -Path $Stage3Exe).Hash.ToLowerInvariant()
        Write-Host "  stage2/zynxc_2 : $Hash2"
        Write-Host "  stage3/zynxc_3 : $Hash3"
        if ($Hash2 -ne $Hash3) {
            throw "native fixed point violated: sha256(zynxc_2) != sha256(zynxc_3)"
        }
        Write-Host "  FIXED POINT VERIFIED: sha256(zynxc_2) == sha256(zynxc_3)"

        Write-Host "[5/5] Building & running pure-Zynx tools (zxtest + zxfmt + zxdb + zxprof + zxpkg + zxdoc)..."
        $ZxTestStage2Exe = Join-Path $VerifyDir "zxtest$ExeSuffix"
        $ZxTestFinalExe = Join-Path $OutRoot "zxtest$ExeSuffix"
        $ZxFmtStage2Exe = Join-Path $VerifyDir "zxfmt$ExeSuffix"
        $ZxFmtFinalExe = Join-Path $OutRoot "zxfmt$ExeSuffix"
        $ZxDbStage2Exe = Join-Path $VerifyDir "zxdb$ExeSuffix"
        $ZxDbFinalExe = Join-Path $OutRoot "zxdb$ExeSuffix"
        $ZxProfStage2Exe = Join-Path $VerifyDir "zxprof$ExeSuffix"
        $ZxProfFinalExe = Join-Path $OutRoot "zxprof$ExeSuffix"
        $ZxPkgStage2Exe = Join-Path $VerifyDir "zxpkg$ExeSuffix"
        $ZxPkgFinalExe = Join-Path $OutRoot "zxpkg$ExeSuffix"
        $ZxDocStage2Exe = Join-Path $VerifyDir "zxdoc$ExeSuffix"
        $ZxDocFinalExe = Join-Path $OutRoot "zxdoc$ExeSuffix"
        & $Stage2Exe build -O2 --std-dir $StdDir --target $Target (Join-Path $RepoRoot "tools/zxtest/zxtest.zm") -o $ZxTestStage2Exe
        if ($LASTEXITCODE -ne 0) {
            throw "failed to build tools/zxtest/zxtest.zm"
        }
        & $Stage2Exe build -O2 --std-dir $StdDir --target $Target (Join-Path $RepoRoot "tools/zxfmt/zxfmt.zm") -o $ZxFmtStage2Exe
        if ($LASTEXITCODE -ne 0) {
            throw "failed to build tools/zxfmt/zxfmt.zm"
        }
        & $Stage2Exe build -O2 --std-dir $StdDir --target $Target (Join-Path $RepoRoot "tools/zxdb/zxdb.zm") -o $ZxDbStage2Exe
        if ($LASTEXITCODE -ne 0) {
            throw "failed to build tools/zxdb/zxdb.zm"
        }
        & $Stage2Exe build -O2 --std-dir $StdDir --target $Target (Join-Path $RepoRoot "tools/zxprof/zxprof.zm") -o $ZxProfStage2Exe
        if ($LASTEXITCODE -ne 0) {
            throw "failed to build tools/zxprof/zxprof.zm"
        }
        & $Stage2Exe build -O2 --std-dir $StdDir --target $Target (Join-Path $RepoRoot "tools/zxpkg/zxpkg.zm") -o $ZxPkgStage2Exe
        if ($LASTEXITCODE -ne 0) {
            throw "failed to build tools/zxpkg/zxpkg.zm"
        }
        & $Stage2Exe build -O2 --std-dir $StdDir --target $Target (Join-Path $RepoRoot "tools/zxdoc/zxdoc.zm") -o $ZxDocStage2Exe
        if ($LASTEXITCODE -ne 0) {
            throw "failed to build tools/zxdoc/zxdoc.zm"
        }
        $env:PATH = $SavedPath
        & $ZxTestStage2Exe --zynxc $Stage2Exe --std-dir $StdDir --root $RepoRoot
        if ($LASTEXITCODE -ne 0) {
            throw "zxtest suite failed"
        }
        & $ZxFmtStage2Exe --verify (Join-Path $RepoRoot "tools/zxfmt/main.zx")
        if ($LASTEXITCODE -ne 0) { throw "zxfmt --verify failed on tools/zxfmt/main.zx" }
        & $ZxFmtStage2Exe --check (Join-Path $RepoRoot "tools/zxfmt/main.zx")
        if ($LASTEXITCODE -ne 0) { throw "zxfmt --check failed on tools/zxfmt/main.zx" }
        & $ZxFmtStage2Exe --verify (Join-Path $RepoRoot "lib/zynx_syntax/lexer.zx")
        if ($LASTEXITCODE -ne 0) { throw "zxfmt --verify failed on lib/zynx_syntax/lexer.zx" }
        & $ZxFmtStage2Exe --verify (Join-Path $RepoRoot "lib/zynx_syntax/cst.zx")
        if ($LASTEXITCODE -ne 0) { throw "zxfmt --verify failed on lib/zynx_syntax/cst.zx" }
        Write-Host "  [PASS] zxfmt self-check & CST/idempotence/comment verification"
        if ($Target -eq "windows-x86" -or $Target -eq "windows-arm") {
            $DbgWin = Join-Path $VerifyDir "dbg_sample_win.exe"
            & $Stage2Exe build -g --std-dir $StdDir --target $Target (Join-Path $RepoRoot "tests/cases/003_struct_ptr.zx") -o $DbgWin
            if ($LASTEXITCODE -ne 0) { throw "failed to build -g sample" }
            $InspectOut = (& $ZxDbStage2Exe inspect $DbgWin) -join "`n"
            if ($LASTEXITCODE -ne 0 -or ($InspectOut -notmatch "PE32 \(DWARF-in-PE\)")) {
                throw "zxdb inspect failed on PE32 DWARF-in-PE sample"
            }
            Remove-Item -Force $DbgWin -ErrorAction SilentlyContinue
            Write-Host "  [PASS] zxdb v0 inspect verification ($Target PE32)"
        } else {
            $DbgWin = Join-Path $VerifyDir "dbg_sample_win.exe"
            & $Stage2Exe build -g --std-dir $StdDir --target windows-x64 (Join-Path $RepoRoot "tests/cases/003_struct_ptr.zx") -o $DbgWin
            if ($LASTEXITCODE -ne 0) { throw "failed to build -g sample" }
            $InspectOut = (& $ZxDbStage2Exe inspect $DbgWin) -join "`n"
            if ($LASTEXITCODE -ne 0 -or ($InspectOut -notmatch "PE32\+ \(DWARF-in-PE\)")) {
                throw "zxdb inspect failed on DWARF-in-PE sample"
            }
            Remove-Item -Force $DbgWin -ErrorAction SilentlyContinue
            Write-Host "  [PASS] zxdb v0 inspect verification"
        }
        $ProfTrace = Join-Path $VerifyDir "sample.zprof"
        $ProfBin = Join-Path $VerifyDir "prof_sample_bin$ExeSuffix"
        & $Stage2Exe build --profile $ProfTrace --std-dir $StdDir --target $Target (Join-Path $RepoRoot "tests/cases/003_struct_ptr.zx") -o $ProfBin
        if ($LASTEXITCODE -ne 0) { throw "failed to build --profile sample" }
        $ProfChrome = (& $ZxProfStage2Exe chrome $ProfTrace) -join "`n"
        if ($LASTEXITCODE -ne 0 -or ($ProfChrome -notmatch '"traceEvents"') -or ($ProfChrome -notmatch '"name":"sema"')) {
            throw "zxprof chrome failed: $ProfChrome"
        }
        $ProfFlame = (& $ZxProfStage2Exe flamegraph $ProfTrace) -join "`n"
        if ($LASTEXITCODE -ne 0 -or ($ProfFlame -notmatch 'compile;sema')) {
            throw "zxprof flamegraph failed: $ProfFlame"
        }
        $ProfSum = (& $ZxProfStage2Exe summary $ProfTrace) -join "`n"
        if ($LASTEXITCODE -ne 0 -or ($ProfSum -notmatch 'NAME') -or ($ProfSum -notmatch 'codegen')) {
            throw "zxprof summary failed: $ProfSum"
        }
        Remove-Item -Force $ProfTrace, $ProfBin -ErrorAction SilentlyContinue
        Write-Host "  [PASS] zxprof chrome/flamegraph/summary from --profile ZPROF1 trace"
        $PkgDemoDir = Join-Path $VerifyDir "pkg_demo"
        Remove-Item -Recurse -Force $PkgDemoDir -ErrorAction SilentlyContinue
        & $ZxPkgStage2Exe init demo --dir $PkgDemoDir | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "zxpkg init failed" }
        $PkgB1 = (& $ZxPkgStage2Exe build --dir $PkgDemoDir --zynxc $Stage2Exe --std-dir $StdDir --target $Target) -join "`n"
        if ($LASTEXITCODE -ne 0 -or ($PkgB1 -notmatch 'built')) {
            throw "zxpkg build 1 failed: $PkgB1"
        }
        $PkgB2 = (& $ZxPkgStage2Exe build --dir $PkgDemoDir --zynxc $Stage2Exe --std-dir $StdDir --target $Target) -join "`n"
        if ($LASTEXITCODE -ne 0 -or ($PkgB2 -notmatch 'cache hit')) {
            throw "zxpkg incremental cache hit failed: $PkgB2"
        }
        $PkgVer = (& $ZxPkgStage2Exe verify --lock (Join-Path $PkgDemoDir "zynx.lock")) -join "`n"
        if ($LASTEXITCODE -ne 0 -or ($PkgVer -notmatch 'verified 1 artifact')) {
            throw "zxpkg verify failed: $PkgVer"
        }
        Remove-Item -Recurse -Force $PkgDemoDir -ErrorAction SilentlyContinue
        Write-Host "  [PASS] zxpkg init/build/incremental-cache-hit/lock-verify"
        & $ZxDocStage2Exe --check --check-markers (Join-Path $RepoRoot "lib/zynx_syntax")
        if ($LASTEXITCODE -ne 0) { throw "zxdoc --check-markers failed on lib/zynx_syntax" }
        & $ZxDocStage2Exe --check --check-markers (Join-Path $RepoRoot "tools/zxdoc")
        if ($LASTEXITCODE -ne 0) { throw "zxdoc --check-markers failed on tools/zxdoc" }
        Write-Host "  [PASS] zxdoc comment & marker verification"
        # Pure-Zynx binary & ZXA1 .zp format gate (zero Python dependency; mirrors scripts/bootstrap_selfhosted.sh).
        & $ZxTestStage2Exe --verify-binfmt -q `
            $Stage2Exe $ZxTestStage2Exe $ZxFmtStage2Exe `
            $ZxDbStage2Exe $ZxProfStage2Exe $ZxPkgStage2Exe $ZxDocStage2Exe
        if ($LASTEXITCODE -ne 0) {
            throw "zxtest --verify-binfmt failed on canonical Windows artifacts"
        }
        $ZpSmokeDir = Join-Path $VerifyDir "zp_smoke"
        Remove-Item -Recurse -Force $ZpSmokeDir -ErrorAction SilentlyContinue
        New-Item -ItemType Directory -Force -Path (Join-Path $ZpSmokeDir "src") | Out-Null
        try {
            Set-Content -Path (Join-Path $ZpSmokeDir "manifest.zm") -Encoding UTF8 -Value @(
                'name = "smoke"',
                'version = "0.1.0"',
                'kind = "lib"',
                'exports = ["src/lib.zx"]',
                '',
                '[dependencies]'
            )
            Set-Content -Path (Join-Path $ZpSmokeDir "src/lib.zx") -Encoding UTF8 -Value @(
                'pub fn add(int a, int b) => int {',
                '    return a + b;',
                '}'
            )
            $SmokeZp = Join-Path $ZpSmokeDir "smoke.zp"
            & $ZxPkgStage2Exe pack --dir $ZpSmokeDir -o $SmokeZp --zynxc $Stage2Exe --std-dir $StdDir | Out-Null
            if ($LASTEXITCODE -ne 0) {
                throw "zxpkg pack smoke failed"
            }
            & $ZxTestStage2Exe --verify-binfmt -q $SmokeZp
            if ($LASTEXITCODE -ne 0) {
                throw "zxtest --verify-binfmt failed on zxpkg pack .zp (ZXA1) smoke artifact"
            }
            $SmokeInsp = (& $ZxPkgStage2Exe inspect $SmokeZp) -join "`n"
            if ($LASTEXITCODE -ne 0 -or ($SmokeInsp -notmatch 'source=ZXD1')) {
                throw "zxpkg inspect missing ZXD1 on smoke artifact: $SmokeInsp"
            }
        } finally {
            Remove-Item -Recurse -Force $ZpSmokeDir -ErrorAction SilentlyContinue
        }
        Write-Host "  [PASS] pure-Zynx canonical binary & ZXA1 .zp format checks"
        $env:PATH = ""

        Write-Host "Publishing verified canonical compiler & tools..."
        $PublishDir = Join-Path $OutRoot ".publish"
        $OldStdDir = Join-Path $OutRoot ".std-old"
        $OutStdDir = Join-Path $OutRoot "std"
        Remove-Item -Recurse -Force $PublishDir, $OldStdDir -ErrorAction SilentlyContinue
        New-Item -ItemType Directory -Force -Path (Join-Path $PublishDir "std") | Out-Null
        Copy-Item -Force $Stage2Exe (Join-Path $PublishDir "zynxc$ExeSuffix")
        Copy-Item -Force $ZxTestStage2Exe (Join-Path $PublishDir "zxtest$ExeSuffix")
        Copy-Item -Force $ZxFmtStage2Exe (Join-Path $PublishDir "zxfmt$ExeSuffix")
        Copy-Item -Force $ZxDbStage2Exe (Join-Path $PublishDir "zxdb$ExeSuffix")
        Copy-Item -Force $ZxProfStage2Exe (Join-Path $PublishDir "zxprof$ExeSuffix")
        Copy-Item -Force $ZxPkgStage2Exe (Join-Path $PublishDir "zxpkg$ExeSuffix")
        Copy-Item -Force $ZxDocStage2Exe (Join-Path $PublishDir "zxdoc$ExeSuffix")
        $publishStd = Join-Path $PublishDir "std"
        Copy-Item -Force (Join-Path $StdDir "std.zm") $publishStd
        Get-ChildItem -Path $StdDir -Directory | ForEach-Object {
            $dstSub = Join-Path $publishStd $_.Name
            New-Item -ItemType Directory -Force -Path $dstSub | Out-Null
            Copy-Item -Force (Join-Path $_.FullName "*.zx") $dstSub
            $modZm = Join-Path $_.FullName "mod.zm"
            if (Test-Path $modZm) {
                Copy-Item -Force $modZm $dstSub
            }
        }
        if (Test-Path $OutStdDir) {
            Move-Item -Force $OutStdDir $OldStdDir
        }
        Move-Item -Force (Join-Path $PublishDir "std") $OutStdDir
        Copy-Item -Force (Join-Path $PublishDir "zynxc$ExeSuffix") $FinalExe
        Copy-Item -Force (Join-Path $PublishDir "zxtest$ExeSuffix") $ZxTestFinalExe
        Copy-Item -Force (Join-Path $PublishDir "zxfmt$ExeSuffix") $ZxFmtFinalExe
        Copy-Item -Force (Join-Path $PublishDir "zxdb$ExeSuffix") $ZxDbFinalExe
        Copy-Item -Force (Join-Path $PublishDir "zxprof$ExeSuffix") $ZxProfFinalExe
        Copy-Item -Force (Join-Path $PublishDir "zxpkg$ExeSuffix") $ZxPkgFinalExe
        Copy-Item -Force (Join-Path $PublishDir "zxdoc$ExeSuffix") $ZxDocFinalExe
        Remove-Item -Recurse -Force $PublishDir, $OldStdDir -ErrorAction SilentlyContinue
        $FinalHash = (Get-FileHash -Algorithm SHA256 -Path $FinalExe).Hash.ToLowerInvariant()
        if ($FinalHash -ne $Hash2) {
            throw "canonical compiler differs from verified stage2"
        }
        Write-Host "  Canonical native compiler : $FinalExe"
        Write-Host "  Canonical native test tool: $ZxTestFinalExe"
        Write-Host "  Canonical native formatter: $ZxFmtFinalExe"
        Write-Host "  Canonical native debugger : $ZxDbFinalExe"
        Write-Host "  Canonical native profiler : $ZxProfFinalExe"
        Write-Host "  Canonical native pkg mgr  : $ZxPkgFinalExe"
        Write-Host "  Canonical native doc tool : $ZxDocFinalExe"

        if ($PublishStage0) {
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $DefaultStage0) | Out-Null
            Copy-Item -Force $Stage2Exe $DefaultStage0
            Write-Host "  Published stage0 binary: $DefaultStage0 (sha256=$Hash2)"
        }

        if ($WithWasm) {
            Write-Host ""
            Write-Host "[wasm] Building zynxc.wasm and verifying fixed-point..."
            $env:PATH = $SavedPath
            if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
                Write-Host "  [skip] node not found; skipping WASM execution check"
            } else {
                $WasmOut = Join-Path $OutRoot "zynxc.wasm"
                & $FinalExe build --std-dir (Join-Path $RepoRoot "std") --target wasm32-browser `
                    --wasm-stack-size 16777216 --wasm-initial-memory 512 `
                    (Join-Path $RepoRoot "compiler_zx/main.zx") -o $WasmOut
                if ($LASTEXITCODE -ne 0) { throw "failed to build zynxc.wasm" }
                $WasmCheck = @"
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { createZynxHost, ZynxVfs } from './web/zynx-host.mjs';
const dec = new TextDecoder();
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex');
function mountDir(vfs, hostDir, vDir) {
  for (const ent of fs.readdirSync(hostDir, { withFileTypes: true })) {
    const hp = path.join(hostDir, ent.name);
    const vp = vDir + '/' + ent.name;
    if (ent.isDirectory()) mountDir(vfs, hp, vp);
    else if (ent.name.endsWith('.zx') || ent.name.endsWith('.zm')) vfs.writeFile(vp, fs.readFileSync(hp));
  }
}
const gen1 = fs.readFileSync(process.env.ZYNX_WASM_OUT);
const runSelf = async (bin) => {
  const vfs = new ZynxVfs();
  mountDir(vfs, 'std', '/std');
  mountDir(vfs, 'compiler_zx', '/compiler_zx');
  mountDir(vfs, 'lib', '/lib');
  let err = '';
  const h = createZynxHost({
    args: ['zynxc','build','--std-dir','/std','--target','wasm32-browser','--wasm-stack-size','16777216','--wasm-initial-memory','512','/compiler_zx/main.zx','-o','/out.wasm'],
    vfs,
    onStderr: (b) => err += dec.decode(b),
  });
  await h.instantiate(bin);
  const rc = h.run();
  if (rc !== 0) { console.error(err); process.exit(1); }
  return vfs.readFile('/out.wasm');
};
const gen2 = await runSelf(gen1);
const gen3 = await runSelf(gen2);
if (sha(gen2) !== sha(gen3)) { console.error('WASM fixed-point mismatch'); process.exit(1); }
console.log('  [PASS] zynxc.wasm fixed-point sha256=' + sha(gen2));
"@
                $env:ZYNX_WASM_OUT = $WasmOut
                $WasmCheck | node --input-type=module -
                if ($LASTEXITCODE -ne 0) { throw "zynxc.wasm fixed-point verification failed" }
            }
        }

        Write-Host ""
        Write-Host "ALL RUST-FREE SELF-HOSTED BOOTSTRAP CHECKS PASSED!"
    }
    finally {
        $env:PATH = $SavedPath
    }
}
finally {
    Pop-Location
}
