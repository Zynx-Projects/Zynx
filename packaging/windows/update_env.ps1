# SPDX-License-Identifier: MIT OR Apache-2.0
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("add", "remove")]
    [string]$Action,

    [Parameter(Mandatory = $true)]
    [ValidateSet("Machine", "User")]
    [string]$Scope,

    [string]$BinDir = "",
    [string]$StdDir = ""
)

$ErrorActionPreference = "Stop"

function Normalize-PathEntry([string]$p) {
    if ([string]::IsNullOrWhiteSpace($p)) { return "" }
    return $p.Trim().TrimEnd('\')
}

function Broadcast-EnvironmentChange {
    Add-Type -Namespace "ZynxInstaller" -Name "NativeMethods" -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll", SetLastError = true, CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
public static extern System.IntPtr SendMessageTimeout(
    System.IntPtr hWnd,
    uint Msg,
    System.UIntPtr wParam,
    string lParam,
    uint fuFlags,
    uint uTimeout,
    out System.UIntPtr lpdwResult);
'@
    [System.UIntPtr]$result = [System.UIntPtr]::Zero
    [void][ZynxInstaller.NativeMethods]::SendMessageTimeout(
        [System.IntPtr]0xffff,
        0x001A, # WM_SETTINGCHANGE
        [System.UIntPtr]::Zero,
        "Environment",
        0x0002, # SMTO_ABORTIFHUNG
        5000,
        [ref]$result
    )
}

if ($Scope -eq "Machine") {
    $hive = [Microsoft.Win32.RegistryHive]::LocalMachine
    $subKey = "SYSTEM\CurrentControlSet\Control\Session Manager\Environment"
} else {
    $hive = [Microsoft.Win32.RegistryHive]::CurrentUser
    $subKey = "Environment"
}

$baseKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey($hive, [Microsoft.Win32.RegistryView]::Registry64)
try {
    $envKey = $baseKey.OpenSubKey($subKey, $true)
    if ($null -eq $envKey) {
        throw "Failed to open environment registry key ($Scope): $subKey"
    }
    try {
        $changed = $false

        if (-not [string]::IsNullOrWhiteSpace($BinDir)) {
            $normTarget = Normalize-PathEntry $BinDir
            $rawVal = $envKey.GetValue("Path", $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            $origKind = if ($null -ne $rawVal) { $envKey.GetValueKind("Path") } else { [Microsoft.Win32.RegistryValueKind]::ExpandString }
            $rawPath = if ($null -ne $rawVal) { [string]$rawVal } else { "" }
            $hasTrailingSemi = $rawPath.EndsWith(";")
            $entries = @()
            if (-not [string]::IsNullOrEmpty($rawPath)) {
                $parts = @($rawPath -split ';')
                if ($hasTrailingSemi -and $parts.Count -gt 0 -and $parts[$parts.Count - 1] -eq "") {
                    $entries = if ($parts.Count -gt 1) { @($parts[0..($parts.Count - 2)]) } else { @() }
                } else {
                    $entries = $parts
                }
            }

            if ($Action -eq "add") {
                $exists = $false
                foreach ($e in $entries) {
                    if ((Normalize-PathEntry $e).Equals($normTarget, [System.StringComparison]::OrdinalIgnoreCase)) {
                        $exists = $true
                        break
                    }
                }
                if (-not $exists) {
                    $entries += $BinDir.TrimEnd('\')
                    $newPath = ($entries -join ';')
                    if ($hasTrailingSemi) { $newPath += ";" }
                    $envKey.SetValue("Path", $newPath, $origKind)
                    $changed = $true
                }
            } else {
                $filtered = @()
                foreach ($e in $entries) {
                    if ((Normalize-PathEntry $e).Equals($normTarget, [System.StringComparison]::OrdinalIgnoreCase)) {
                        $changed = $true
                    } else {
                        $filtered += $e
                    }
                }
                if ($changed) {
                    $newPath = ($filtered -join ';')
                    if ($hasTrailingSemi) { $newPath += ";" }
                    $envKey.SetValue("Path", $newPath, $origKind)
                }
            }
        }

        if (-not [string]::IsNullOrWhiteSpace($StdDir)) {
            $normStd = Normalize-PathEntry $StdDir
            $curStd = $envKey.GetValue("ZYNX_STD_DIR", $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            if ($Action -eq "add") {
                $targetVal = $StdDir.TrimEnd('\')
                if ($null -eq $curStd -or -not ([string]$curStd).Equals($targetVal, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $envKey.SetValue("ZYNX_STD_DIR", $targetVal, [Microsoft.Win32.RegistryValueKind]::String)
                    $changed = $true
                }
            } else {
                if ($null -ne $curStd -and (Normalize-PathEntry ([string]$curStd)).Equals($normStd, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $envKey.DeleteValue("ZYNX_STD_DIR", $false)
                    $changed = $true
                }
            }
        }

        if ($changed) {
            Broadcast-EnvironmentChange
        }
    } finally {
        $envKey.Dispose()
    }
} finally {
    $baseKey.Dispose()
}
exit 0
