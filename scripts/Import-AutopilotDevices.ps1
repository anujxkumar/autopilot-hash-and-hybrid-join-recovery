<#
.SYNOPSIS
    Uploads Autopilot hardware hashes from a CSV through Microsoft Graph (app-only).

.DESCRIPTION
    Checks the local clock against Microsoft's servers first (a skewed clock causes token
    errors), gets a token with client credentials, posts each row to
    /deviceManagement/importedWindowsAutopilotDeviceIdentities, then requests an Autopilot sync.

    App registration: application permission DeviceManagementServiceConfig.ReadWrite.All
    with admin consent.

.PARAMETER CsvPath
    CSV with 'Device Serial Number', 'Hardware Hash' and optional 'Group Tag' columns.

.EXAMPLE
    .\Import-AutopilotDevices.ps1 -CsvPath .\all.csv -TenantId <tenant> -ClientId <app-id> -ClientSecret (Read-Host -AsSecureString)
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $CsvPath,
    [Parameter(Mandatory)] [string] $TenantId,
    [Parameter(Mandatory)] [string] $ClientId,
    [Parameter(Mandatory)] [securestring] $ClientSecret,
    [int] $MaxSkewMinutes = 5
)

# 1. Clock check
$resp = Invoke-WebRequest -Uri 'https://login.microsoftonline.com' -Method Head -UseBasicParsing
$serverTime = [datetime]::Parse($resp.Headers['Date']).ToUniversalTime()
$skew = [math]::Abs(((Get-Date).ToUniversalTime() - $serverTime).TotalMinutes)
if ($skew -gt $MaxSkewMinutes) {
    throw ("Local clock is {0:N1} minutes off. Fix time first (w32tm /resync /force) and retry." -f $skew)
}

# 2. Token
$plain = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($ClientSecret))
$token = (Invoke-RestMethod -Method Post -Uri "https://login.microsoftonline.com/$TenantId/oauth2/v2.0/token" -Body @{
    client_id = $ClientId; client_secret = $plain; scope = 'https://graph.microsoft.com/.default'; grant_type = 'client_credentials'
}).access_token
$plain = $null
$headers = @{ Authorization = "Bearer $token"; 'Content-Type' = 'application/json' }
$base = 'https://graph.microsoft.com/v1.0/deviceManagement'

# 3. Import
$rows = Import-Csv $CsvPath
$results = foreach ($r in $rows) {
    $body = @{
        '@odata.type'      = '#microsoft.graph.importedWindowsAutopilotDeviceIdentity'
        serialNumber       = $r.'Device Serial Number'
        hardwareIdentifier = $r.'Hardware Hash'
        groupTag           = $r.'Group Tag'
        productKey         = ''
    } | ConvertTo-Json
    try {
        $x = Invoke-RestMethod -Method Post -Uri "$base/importedWindowsAutopilotDeviceIdentities" -Headers $headers -Body $body
        [pscustomobject]@{ Serial = $r.'Device Serial Number'; ImportId = $x.id; Result = 'Submitted' }
    } catch {
        [pscustomobject]@{ Serial = $r.'Device Serial Number'; ImportId = ''; Result = $_.Exception.Message }
    }
}
$results | Format-Table -AutoSize

# 4. Check import state after a short wait, then sync
Start-Sleep -Seconds 30
foreach ($r in $results | Where-Object ImportId) {
    $s = Invoke-RestMethod -Uri "$base/importedWindowsAutopilotDeviceIdentities/$($r.ImportId)" -Headers $headers
    "{0}: {1} {2}" -f $r.Serial, $s.state.deviceImportStatus, $s.state.deviceErrorName
}
try {
    Invoke-RestMethod -Method Post -Uri "$base/windowsAutopilotSettings/sync" -Headers $headers | Out-Null
    'Autopilot sync requested.'
} catch { Write-Warning "Sync request failed: $($_.Exception.Message)" }
