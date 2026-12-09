# Bench runbook: manual hybrid join and Intune enrollment

For an engineer preparing a new Windows 11 device when Autopilot can't be used. Allow ~30 minutes per device.

## You need
- The device on a wired network that can reach a domain controller
- A domain account allowed to join computers and run the fallback script
- `Invoke-HybridJoinFallback.ps1` on a USB stick
- The user's name (they sign in at the end)

## Steps
1. **Power on** → choose region and keyboard.
2. At the account screen, create a **local admin** account (on Pro editions use *Sign-in options → Domain join instead*; if the build doesn't offer a local account, use your organisation's approved provisioning method).
3. Sign in as the local admin. Run Windows Update until no updates remain.
4. **Join the domain:** `Win+R` → `sysdm.cpl` → *Change* → Domain: `corp.example.com` → enter the domain account → restart.
5. Sign in as the **domain admin** account.
6. Open PowerShell **as administrator** and run:
   ```powershell
   Set-ExecutionPolicy -Scope Process Bypass -Force
   E:\Invoke-HybridJoinFallback.ps1 -TargetOU 'OU=Intune Pilot,OU=Machines,DC=corp,DC=example,DC=com' -DomainController dc01.corp.example.com -SyncServer aadc01.corp.example.com
   ```
7. Wait for the script to show `AzureAdJoined : YES`. If it says *not hybrid joined yet*, wait 5 minutes and run it again.
8. Sign out. Have the **user** sign in with their own account. Wait 10–15 minutes.
9. Check: **Settings → Accounts → Access work or school** shows *Connected to corp.example.com's Active Directory* and an **Info** button (that means Intune management).
10. Run `dsregcmd /status` and note `AzureAdJoined`, `DomainJoined`, `AzureAdPrt` in the device list.

## If something fails
| Problem | Do this |
|---|---|
| Domain join fails | Check DNS on the NIC points to the DCs; `nltest /dsgetdc:corp.example.com` |
| Script can't reach the DC or sync server | WinRM blocked; ask the server team or run the steps manually |
| Hybrid joined but no Intune **Info** button | User must sign in; check the user is in the MDM user scope group |
| Error `0xCAA2000C` in enrollment events | Token needed user interaction; user signs out/in and the enrollment retries |

## Hand over to the user
Device name, how to sign in, how to reach support.
