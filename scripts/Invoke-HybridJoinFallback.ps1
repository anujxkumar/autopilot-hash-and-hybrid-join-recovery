<#
.SYNOPSIS
    Finishes a manual Microsoft Entra hybrid join and starts Intune auto-enrollment on a freshly
    domain-joined device.

.DESCRIPTION
    Run on the device after it has been joined to the domain and rebooted, signed in as a domain
    admin. Steps:
      1. Move this computer's AD object to the OU that Entra Connect syncs (via the DC, no RSAT needed).
      2. Run an Entra Connect delta sync on the sync server.
      3. Trigger the Automatic-Device-Join task, wait, trigger again.
      4. Start MDM auto-enrollment (user credential by default, or device credential).
      5. Print the join and enrollment state.

.EXAMPLE
    .\Invoke-HybridJoinFallback.ps1 -TargetOU 'OU=Intune Pilot,OU=Machines,DC=corp,DC=example,DC=com' `
        -DomainController dc01.corp.example.com -SyncServer aadc01.corp.example.com -WaitMinutes 4

.NOTES
    The account you're prompted for needs rights to move computer objects and to run
    Start-ADSyncSyncCycle (ADSyncOperators/Admins) on the sync server. WinRM must be allowed
    to both servers.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $TargetOU,
    [Parameter(Mandatory)] [string] $DomainController,
    [Parameter(Mandatory)] [string] $SyncServer,
    [int] $WaitMinutes = 4,
    [switch] $UseDeviceCredential,
    [pscredential] $Credential = (Get-Credential -Message 'Domain account that can move computers and run AD sync')
)

$name = $env:COMPUTERNAME
function Step($m) { Write-Host "`n== $m" -ForegroundColor Cyan }

Step "Moving $name to $TargetOU"
Invoke-Command -ComputerName $DomainController -Credential $Credential -ScriptBlock {
    param($n, $ou)
    Import-Module ActiveDirectory
    $c = Get-ADComputer -Identity $n
    if ($c.DistinguishedName -notlike "*,$ou") { $c | Move-ADObject -TargetPath $ou; "moved" } else { "already in target OU" }
} -ArgumentList $name, $TargetOU

Step "Delta sync on $SyncServer"
Invoke-Command -ComputerName $SyncServer -Credential $Credential -ScriptBlock {
    Import-Module ADSync
    Start-ADSyncSyncCycle -PolicyType Delta | Select-Object Result
}

Step 'Triggering Automatic-Device-Join'
schtasks /Run /TN '\Microsoft\Windows\Workplace Join\Automatic-Device-Join' | Out-Null
Write-Host "Waiting $WaitMinutes minute(s) for the device object to sync to Entra ID..."
Start-Sleep -Seconds ($WaitMinutes * 60)
schtasks /Run /TN '\Microsoft\Windows\Workplace Join\Automatic-Device-Join' | Out-Null
Start-Sleep -Seconds 30

Step 'Join state'
$ds = dsregcmd /status
$ds | Select-String 'AzureAdJoined|DomainJoined|DeviceId|TenantName|AzureAdPrt ' | ForEach-Object { $_.Line.Trim() }

if (($ds | Select-String 'AzureAdJoined : YES')) {
    Step 'Starting MDM auto-enrollment'
    $arg = if ($UseDeviceCredential) { '/c /AutoEnrollMDMUsingAADDeviceCredential' } else { '/c /AutoEnrollMDM' }
    Start-Process -FilePath "$env:WINDIR\System32\deviceenroller.exe" -ArgumentList $arg -Wait
    Start-Sleep -Seconds 20
    $enr = Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Enrollments' -ErrorAction SilentlyContinue |
        Get-ItemProperty | Where-Object { $_.ProviderID -eq 'MS DM Server' }
    if ($enr) { "Intune enrollment found for UPN: $($enr.UPN)" }
    else { 'No Intune enrollment yet. Have the assigned user sign in, then check Event Viewer > DeviceManagement-Enterprise-Diagnostics-Provider > Admin.' }
} else {
    Write-Warning 'Not hybrid joined yet. Re-run in a few minutes, or check that the OU is in Entra Connect scope.'
}
