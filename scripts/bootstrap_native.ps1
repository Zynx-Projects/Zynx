param(
    [switch]$WithRustSeed,
    [switch]$SkipCargoBuild,
    [switch]$PublishStage0,
    [string]$Stage0 = $env:ZYNX_STAGE0,
    [switch]$SkipStage0Hash
)

# Zero-C-compiler native bootstrap entry point (forwarding wrapper).
#
# Delegates to `scripts/bootstrap_selfhosted.ps1` using
# `bootstrap/stage0/zynxc-<target>(.exe)`.
#
# Note: The legacy Rust seed compiler (`bootstrap_rs/`) was split out to
# `Zynx-Seed`; `-WithRustSeed` is no longer supported in this repository.

$ErrorActionPreference = "Stop"

if ($WithRustSeed -or $SkipCargoBuild) {
    [Console]::Error.WriteLine("error: -WithRustSeed / -SkipCargoBuild are no longer supported; bootstrap_rs/ moved to Zynx-Seed.")
    [Console]::Error.WriteLine("hint: use 'ZYNX_SEED_DIR=../Zynx-Seed bash scripts/ddc_check.sh' for seed comparison,")
    [Console]::Error.WriteLine("      or run 'scripts/bootstrap_selfhosted.ps1' with a pinned stage0 binary.")
    exit 2
}

$SelfHosted = Join-Path $PSScriptRoot "bootstrap_selfhosted.ps1"
$ForwardParams = @{}
if ($Stage0) { $ForwardParams["Stage0"] = $Stage0 }
if ($SkipStage0Hash) { $ForwardParams["SkipStage0Hash"] = $true }
if ($PublishStage0) { $ForwardParams["PublishStage0"] = $true }
& $SelfHosted @ForwardParams
exit $LASTEXITCODE
