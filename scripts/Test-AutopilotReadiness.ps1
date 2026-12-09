<#
.SYNOPSIS
    Read-only Autopilot readiness check on a Windows device (works at OOBE via Shift+F10).

.DESCRIPTION
    Shows edition and build, whether an OEM (firmware) product key exists, TPM state, time sync,
    DNS and HTTPS reachability of Autopilot-related endpoints, and any Autopilot profile already
    cached on the device.

.EXAMPLE
    .\Test-AutopilotReadiness.ps1
#>
[CmdletBinding()]
param(
    [string[]] $Endpoints = @('ztd.dds.microsoft.com', 'cs.dds.microsoft.com', 'login.microsoftonline.com', 'enterpriseregistration.windows.net')
)

Write-Host '== Windows' -ForegroundColor Cyan
$os = Get-CimInstance Win32_OperatingSystem
$cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
"{0}  EditionID={1}  Build={2}.{3}" -f $os.Caption, $cv.EditionID, $cv.CurrentBuildNumber, $cv.UBR
"Serial: $((Get-CimInstance Win32_BIOS).SerialNumber)"

Write-Host '== Firmware (OEM) product key' -ForegroundColor Cyan
$oa3 = (Get-CimInstance -ClassName SoftwareLicensingService).OA3xOriginalProductKeyDescription
if ($oa3) { "OEM key present: $oa3" } else { 'No OEM key in firmware (common on re-imaged or custom-built devices)' }

Write-Host '== TPM' -ForegroundColor Cyan
try { Get-Tpm | Select-Object TpmPresent, TpmReady, TpmEnabled, TpmActivated, TpmOwned | Format-List }
catch { 'Get-Tpm not available' }

Write-Host '== Time' -ForegroundColor Cyan
"Local time (UTC): $((Get-Date).ToUniversalTime().ToString('s'))"
try {
    $d = (Invoke-WebRequest -Uri 'https://login.microsoftonline.com' -Method Head -UseBasicParsing -TimeoutSec 15).Headers['Date']
    $skew = ((Get-Date).ToUniversalTime() - [datetime]::Parse($d).ToUniversalTime()).TotalMinutes
    "Server time (UTC): $([datetime]::Parse($d).ToUniversalTime().ToString('s'))  skew: {0:N1} min" -f $skew
} catch { "Could not read server time: $($_.Exception.Message)" }

Write-Host '== Network' -ForegroundColor Cyan
foreach ($e in $Endpoints) {
    $dns = try { (Resolve-DnsName $e -ErrorAction Stop | Where-Object IPAddress | Select-Object -First 1).IPAddress } catch { 'NO DNS' }
    $tcp = (Test-NetConnection $e -Port 443 -WarningAction SilentlyContinue).TcpTestSucceeded
    "{0,-38} DNS={1,-16} 443={2}" -f $e, $dns, $tcp
}
netsh winhttp show proxy

Write-Host '== Cached Autopilot profile' -ForegroundColor Cyan
$reg = 'HKLM:\SOFTWARE\Microsoft\Provisioning\Diagnostics\Autopilot'
if (Test-Path $reg) {
    Get-ItemProperty $reg | Select-Object CloudAssignedTenantDomain, CloudAssignedTenantId, DeploymentProfileName, IsAutopilotDisabled, CloudAssignedForcedEnrollment | Format-List
} else { 'No Autopilot diagnostics key (profile not downloaded yet)' }
$file = 'C:\Windows\ServiceState\wmansvc\AutopilotDDSZTDFile.json'
if (Test-Path $file) { "Profile file present: $file ($((Get-Item $file).LastWriteTime))" } else { 'No AutopilotDDSZTDFile.json' }
