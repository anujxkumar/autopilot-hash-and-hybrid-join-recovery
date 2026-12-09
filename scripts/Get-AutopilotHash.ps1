<#
.SYNOPSIS
    Collects the Windows Autopilot hardware hash without the PowerShell Gallery script.

.DESCRIPTION
    Reads the serial number (Win32_BIOS) and the hardware hash (MDM_DevDetail_Ext01 in
    root/cimv2/mdm/dmmap) and writes a CSV in the Intune import format:
        Device Serial Number,Windows Product ID,Hardware Hash[,Group Tag]
    Appends to the file if it already exists, so one USB stick can collect many devices.

.PARAMETER OutputFile
    CSV path. Default: .\<COMPUTERNAME>-autopilot.csv

.PARAMETER GroupTag
    Optional group tag written in a 'Group Tag' column.

.EXAMPLE
    .\Get-AutopilotHash.ps1 -OutputFile D:\hashes\all.csv -GroupTag 'HYB-HQ'

.NOTES
    Run as administrator (works at OOBE via Shift+F10 -> powershell).
#>
[CmdletBinding()]
param(
    [string] $OutputFile = ".\$($env:COMPUTERNAME)-autopilot.csv",
    [string] $GroupTag
)

$serial = (Get-CimInstance -ClassName Win32_BIOS).SerialNumber
$devDetail = Get-CimInstance -Namespace 'root/cimv2/mdm/dmmap' -ClassName 'MDM_DevDetail_Ext01' `
    -Filter "InstanceID='Ext' AND ParentID='./DevDetail'" -ErrorAction SilentlyContinue
$hash = $devDetail.DeviceHardwareData

if (-not $hash) { throw 'No hardware hash returned. Run elevated on Windows 10 1703+ (not in WinPE).' }
if (-not $serial -or $serial -match 'To be filled|Default|^0+$') { Write-Warning "Serial number looks generic: '$serial'" }

$header = 'Device Serial Number,Windows Product ID,Hardware Hash'
$line = "$serial,,$hash"
if ($GroupTag) { $header += ',Group Tag'; $line += ",$GroupTag" }

if (-not (Test-Path $OutputFile)) {
    $header | Set-Content -Path $OutputFile -Encoding ASCII
} else {
    $existing = (Get-Content $OutputFile -TotalCount 1)
    if ($existing -ne $header) { throw "Existing file has a different header ($existing). Use a new file." }
    if (Select-String -Path $OutputFile -SimpleMatch "$serial," -Quiet) { Write-Warning "Serial $serial already in file; skipped."; return }
}
$line | Add-Content -Path $OutputFile -Encoding ASCII
"Added $serial to $OutputFile"
