param(
    [string]$Proposed = "",
    [ValidateSet("", "major", "minor", "patch", "none")]
    [string]$Change = "",
    [ValidateSet("", "nightly", "alpha", "beta", "rc", "release")]
    [string]$Stage = ""
)

$ErrorActionPreference = "Stop"
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..\..\..")).Path

$SemverRegex = '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-((?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)(?:\.(?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?(?:\+([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$'

function Parse-SemVer([string]$v) {
    if ($v -notmatch $SemverRegex) { return $null }
    return [pscustomobject]@{
        Raw   = $v
        Major = [int]$Matches[1]
        Minor = [int]$Matches[2]
        Patch = [int]$Matches[3]
        Pre   = if ($Matches[4]) { $Matches[4] } else { "" }
        Build = if ($Matches[5]) { $Matches[5] } else { "" }
    }
}

function Compare-PrePart([string]$a, [string]$b) {
    $aNum = $a -match '^\d+$'
    $bNum = $b -match '^\d+$'
    if ($aNum -and $bNum) {
        return ([long]$a).CompareTo([long]$b)
    }
    if ($aNum -and -not $bNum) { return -1 }
    if (-not $aNum -and $bNum) { return 1 }
    return [string]::CompareOrdinal($a, $b)
}

function Compare-SemVer($a, $b) {
    foreach ($k in @("Major", "Minor", "Patch")) {
        $c = $a.$k.CompareTo($b.$k)
        if ($c -ne 0) { return $c }
    }
    if (-not $a.Pre -and -not $b.Pre) { return 0 }
    if (-not $a.Pre) { return 1 }
    if (-not $b.Pre) { return -1 }
    $ap = $a.Pre.Split('.')
    $bp = $b.Pre.Split('.')
    $n = [Math]::Min($ap.Count, $bp.Count)
    for ($i = 0; $i -lt $n; $i++) {
        $c = Compare-PrePart $ap[$i] $bp[$i]
        if ($c -ne 0) { return $c }
    }
    return $ap.Count.CompareTo($bp.Count)
}

function Check-StageFormat($sv, [string]$stage) {
    if (-not $stage) { return @() }
    $errs = @()
    switch ($stage) {
        "release" {
            if ($sv.Pre) { $errs += "release stage must not have a pre-release suffix (got '-$($sv.Pre)')" }
        }
        "nightly" {
            if ($sv.Pre -notmatch '^nightly\.(\d{8})$') {
                $errs += "nightly stage must use '-nightly.YYYYMMDD' (UTC date)"
            } else {
                $ds = $Matches[1]
                $dt = [datetime]::MinValue
                if (-not [datetime]::TryParseExact($ds, "yyyyMMdd", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$dt)) {
                    $errs += "invalid UTC calendar date in nightly version: '$ds'"
                }
            }
        }
        "alpha" {
            if ($sv.Pre -notmatch '^alpha\.([1-9][0-9]*)$') {
                $errs += "alpha stage must use '-alpha.N' with positive integer N >= 1 (no leading zeroes)"
            }
        }
        "beta" {
            if ($sv.Pre -notmatch '^beta\.([1-9][0-9]*)$') {
                $errs += "beta stage must use '-beta.N' with positive integer N >= 1 (no leading zeroes)"
            }
        }
        "rc" {
            if ($sv.Pre -notmatch '^rc\.([1-9][0-9]*)$') {
                $errs += "rc stage must use '-rc.N' with positive integer N >= 1 (no leading zeroes)"
            }
        }
    }
    return $errs
}

function Get-Recommended($cur, [string]$change) {
    if ($change -eq "none" -or -not $change) { return $cur.Raw }
    if ($cur.Major -eq 0) {
        if ($change -eq "major" -or $change -eq "minor") {
            return "$($cur.Major).$($cur.Minor + 1).0"
        }
        return "$($cur.Major).$($cur.Minor).$($cur.Patch + 1)"
    }
    switch ($change) {
        "major" { return "$($cur.Major + 1).0.0" }
        "minor" { return "$($cur.Major).$($cur.Minor + 1).0" }
        "patch" { return "$($cur.Major).$($cur.Minor).$($cur.Patch + 1)" }
    }
}

# 1. Collect versions across 9 .zm manifests and 8 source files
$zmFiles = @(
    "compiler_zx/zynx.zm",
    "lib/zynx_syntax/zynx_syntax.zm",
    "std/std.zm",
    "tools/zxdb/zxdb.zm",
    "tools/zxdoc/zxdoc.zm",
    "tools/zxfmt/zxfmt.zm",
    "tools/zxpkg/zxpkg.zm",
    "tools/zxprof/zxprof.zm",
    "tools/zxtest/zxtest.zm"
)
$srcChecks = @(
    @{ path = "compiler_zx/main.zx";         regex = 'zynxc\s+([^\s"\\]+)' },
    @{ path = "compiler_zx/native/dwarf.zx"; regex = 'dw_strtab_intern\("zynxc\s+([^"]+)"\)' },
    @{ path = "tools/zxdb/main.zx";          regex = 'zxdb\s+([^\s"\\]+)' },
    @{ path = "tools/zxdoc/main.zx";         regex = 'zxdoc\s+([^\s"\\]+)' },
    @{ path = "tools/zxfmt/main.zx";         regex = 'zxfmt\s+([^\s"\\]+)' },
    @{ path = "tools/zxpkg/main.zx";         regex = 'zxpkg\s+([^\s"\\]+)' },
    @{ path = "tools/zxprof/main.zx";        regex = 'zxprof\s+([^\s"\\]+)' },
    @{ path = "tools/zxtest/main.zx";        regex = 'zxtest\s+([^\s"\\]+)' }
)

$found = @()
$errors = @()

foreach ($rel in $zmFiles) {
    $full = Join-Path $RepoRoot $rel
    $raw = Get-Content $full -Raw -Encoding UTF8
    if ($raw -match 'version\s+"([^"]+)"\s*;') {
        $found += [pscustomobject]@{ File = $rel; Ver = $Matches[1] }
    } else {
        $errors += "missing version declaration in $rel"
    }
}

foreach ($sc in $srcChecks) {
    $full = Join-Path $RepoRoot $sc.path
    $raw = Get-Content $full -Raw -Encoding UTF8
    $ms = [regex]::Matches($raw, $sc.regex)
    if ($ms.Count -eq 0) {
        $errors += "missing tool version string in $($sc.path)"
    } else {
        foreach ($m in $ms) {
            $v = $m.Groups[1].Value
            if ($v -match '^[vV]?\d') {
                $found += [pscustomobject]@{ File = $sc.path; Ver = $v }
            }
        }
    }
}

$uniqueVers = @($found | Select-Object -ExpandProperty Ver -Unique)
if ($uniqueVers.Count -ne 1) {
    $errors += "version mismatch across manifests/sources: $($uniqueVers -join ', ')"
    foreach ($item in $found) { Write-Host "  $($item.File) => $($item.Ver)" }
}

$curVerStr = if ($uniqueVers.Count -ge 1) { $found[0].Ver } else { "" }
$curSv = if ($curVerStr) { Parse-SemVer $curVerStr } else { $null }
if (-not $curSv) {
    $errors += "current version '$curVerStr' is not valid SemVer 2.0.0"
}

if ($errors.Count -gt 0 -and -not $Proposed) {
    foreach ($e in $errors) { Write-Host "[FAIL] $e" }
    exit 1
}

if (-not $Proposed) {
    Write-Host "[PASS] Version consistency verified: $curVerStr ($($found.Count) locations)"
    exit 0
}

# 2. Validate proposed custom version
$propSv = Parse-SemVer $Proposed
if (-not $propSv) {
    if ($Proposed -match '^v(.*)$') {
        Write-Host "[FAIL] Invalid SemVer '$Proposed': omit leading 'v' in manifests/sources (try '$($Matches[1])')"
    } else {
        Write-Host "[FAIL] Invalid SemVer 2.0.0 string: '$Proposed'"
    }
    exit 1
}

$warnings = @()
if ($curSv) {
    $cmp = Compare-SemVer $propSv $curSv
    if ($cmp -lt 0) {
        $errors += "proposed version '$Proposed' is LOWER than current version '$curVerStr'"
    } elseif ($cmp -eq 0 -and $Change -and $Change -ne "none") {
        $rec = Get-Recommended $curSv $Change
        $errors += "proposed version '$Proposed' equals current '$curVerStr' despite change type '$Change' (recommended: '$rec')"
    }
}

$effectiveStage = $Stage
if (-not $effectiveStage -and $propSv.Pre) {
    if ($propSv.Pre -match '^nightly\.') { $effectiveStage = "nightly" }
    elseif ($propSv.Pre -match '^alpha\.') { $effectiveStage = "alpha" }
    elseif ($propSv.Pre -match '^beta\.') { $effectiveStage = "beta" }
    elseif ($propSv.Pre -match '^rc\.') { $effectiveStage = "rc" }
}
$stageErrs = Check-StageFormat $propSv $effectiveStage
$errors += $stageErrs

# Freeze & SemVer change-level guidance
if ($effectiveStage -eq "beta" -and ($Change -eq "minor" -or $Change -eq "major")) {
    $warnings += "Beta is Feature Freeze: '$Change' features must wait for the next version line"
}
if (($effectiveStage -eq "rc" -or $effectiveStage -eq "release") -and ($Change -eq "minor" -or $Change -eq "major")) {
    $warnings += "$effectiveStage is Code Freeze: only blocker/security patches are allowed (cut a new RC if code changed)"
}

if ($curSv -and $Change -and $Change -ne "none") {
    $recBase = Get-Recommended $curSv $Change
    $recSv = Parse-SemVer $recBase
    $propCore = Parse-SemVer "$($propSv.Major).$($propSv.Minor).$($propSv.Patch)"
    if ($propCore -and (Compare-SemVer $propCore $recSv) -lt 0) {
        $recDisplay = if ($propSv.Pre) { "$recBase-$($propSv.Pre)" } else { $recBase }
        $warnings += "change type '$Change' (SemVer 2.0.0 §4) recommends at least '$recDisplay' (got '$Proposed')"
    }
}

foreach ($w in $warnings) { Write-Host "[WARN] $w" }
if ($errors.Count -gt 0) {
    foreach ($e in $errors) { Write-Host "[FAIL] $e" }
    exit 1
}

$recHint = if ($curSv -and $Change) { Get-Recommended $curSv $Change } else { $Proposed }
Write-Host "[PASS] Proposed version '$Proposed' is valid (current=$curVerStr, change=$Change, stage=$Stage, recommended_core=$recHint)"
exit 0
