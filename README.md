# Windows Autopilot: hardware hash import, profile troubleshooting and manual hybrid join fallback

> **Use this when:** new or re-imaged devices don't get their Autopilot profile (or show "This is not an Autopilot device"), you need hardware hashes without the PowerShell Gallery script, or a batch of hybrid devices must be joined and enrolled manually while the Autopilot issue is worked on.
> **Platforms:** Windows 10/11 Pro/Enterprise/Education, Microsoft Intune, Windows Autopilot (user-driven, Entra join and hybrid join), Microsoft Graph, Active Directory, Microsoft Entra Connect Sync · **Effort:** 1–2 days + per-device minutes · **Risk:** Low–Medium
>
> **Try it:** [Interactive simulation: Autopilot and Intune enrollment](https://anujxkumar.github.io/autopilot.html), practise the console steps in a safe, modelled environment.

> [!NOTE]
> **In plain words:** Windows Autopilot lets a brand-new laptop set itself up for work the first time someone signs in, without an IT person touching it. For that to work, Microsoft must already know the laptop's "fingerprint" (its hardware hash). This guide shows how to collect and upload those fingerprints, why a laptop sometimes says "This is not an Autopilot device", and a safe backup route to get devices joined and managed while the problem is fixed.
>
> **Who it helps:** Anyone rolling out or re-imaging Windows laptops with Intune.  
> **What you end up with:** Every device registered with the right profile, and any stragglers joined and enrolled by a repeatable script.  
> **Real-world size:** 1–2 days of setup, then a few minutes per device. Low to medium risk.

**At a glance**

```mermaid
flowchart LR
  A["Device"] --> B{"Autopilot<br/>profile applied?"}
  B -- yes --> C["OOBE: Entra or<br/>hybrid join"]
  B -- no --> D["Collect hardware hash"]
  D --> E["Import via Graph<br/>or Intune portal"]
  E --> F["Assign profile<br/>to device group"]
  F --> C
  C --> G{"Join works?"}
  G -- no --> H["Fallback: manual hybrid<br/>join + MDM enroll"]
  G -- yes --> I["Enrolled in Intune"]
  H --> I
```

## See it in action

[![Windows Autopilot and Intune simulation](https://anujxkumar.github.io/assets/shot-autopilot-brief.jpg)](https://anujxkumar.github.io/autopilot.html)

*Windows Autopilot and Intune simulation. The simulation uses a fictional company (Contoso) and runs in your browser. [Try it yourself](https://anujxkumar.github.io/autopilot.html) (free, no sign-up).*

## Contents
- [Repository contents](#repository-contents)
- [1. Overview & scope](#1-overview--scope)
- [2. Review / discovery](#2-review--discovery)
- [3. Planning](#3-planning)
- [4. Deployment / configuration](#4-deployment--configuration)
- [5. Validation & testing](#5-validation--testing)
- [6. Rollback](#6-rollback)
- [7. Findings & exceptions](#7-findings--exceptions)
- [8. Lessons learned](#8-lessons-learned)
- [9. Close-out](#9-close-out)
- [References](#references)

## Repository contents
| Path | What it is | Used in |
|---|---|---|
| [`scripts/Get-AutopilotHash.ps1`](scripts/Get-AutopilotHash.ps1) | Collects serial number + hardware hash from WMI (no Gallery module) into the Intune import CSV format, with an optional group tag | [Phase 1](#phase-1--collect-hashes) |
| [`scripts/Import-AutopilotDevices.ps1`](scripts/Import-AutopilotDevices.ps1) | Uploads a hash CSV through Microsoft Graph with an app registration; checks clock skew first | [Phase 2](#phase-2--import-and-assign) |
| [`scripts/Test-AutopilotReadiness.ps1`](scripts/Test-AutopilotReadiness.ps1) | On the device: edition, OEM key, TPM, time, DNS/HTTPS to the Autopilot service, cached profile | [2. Review](#2-review--discovery), [7. Findings](#7-findings--exceptions) |
| [`scripts/Invoke-HybridJoinFallback.ps1`](scripts/Invoke-HybridJoinFallback.ps1) | After a domain join: move the computer to the synced OU, run a delta sync, trigger the hybrid join and MDM auto-enrollment, and report state | [Phase 4](#phase-4--manual-hybrid-join-fallback) |
| [`docs/entry-level-hybrid-join-runbook.md`](docs/entry-level-hybrid-join-runbook.md) | Step-by-step for an engineer at the bench: OOBE → local account → domain join → script → verify | [Phase 4](#phase-4--manual-hybrid-join-fallback) |

---

## 1. Overview & scope
| In scope | Out of scope |
|---|---|
| Hash collection and upload, profile assignment checks, common Autopilot download errors, a scripted hybrid join + Intune enrollment fallback | Designing the Autopilot profiles/ESP from scratch, co-management (see the SCCM → Intune guide), app packaging |

**End state:** every device is registered with the right group tag and profile; devices that can't run Autopilot yet are hybrid joined and Intune enrolled through a repeatable script.

---

## 2. Review / discovery
| Check | How |
|---|---|
| Device appears in Intune → Devices → Windows → Enrollment → **Devices** (Autopilot) with a profile *Assigned* | Portal; profile status can take a while after import |
| Group tag / dynamic group membership | `(device.devicePhysicalIds -any (_ -eq "[OrderID]:<tag>"))` |
| Edition and OEM history (downgrades, re-imaged from another OS) | `.\scripts\Test-AutopilotReadiness.ps1` |
| Network: DNS and HTTPS to the Autopilot service, proxy, SSL inspection | Same script |
| Clock | Same script; wrong time breaks tokens and TLS |
| Hybrid prerequisites: Intune Connector for Active Directory, OU permissions, Entra Connect syncing the computer OU, MDM user scope | Intune / Entra Connect / Entra admin center |

```powershell
# On the device (Shift+F10 at OOBE, then 'powershell')
.\Test-AutopilotReadiness.ps1
```

---

## 3. Planning
| Decision | Recommendation |
|---|---|
| Hash collection | OEM/reseller registration for new hardware; script for existing devices |
| Upload | Portal import for small batches; Graph script for large or repeated batches |
| Group tags | One per profile/site, e.g. `HYB-HQ`, `AAD-STD` |
| Hybrid vs Entra join | Entra join unless something needs line-of-sight to AD at sign-in |
| Fallback | Keep the manual hybrid join runbook ready for batches that can't wait |

---

## 4. Deployment / configuration

### Phase 1 — Collect hashes
On each device (local admin, or at OOBE with Shift+F10):
```powershell
.\Get-AutopilotHash.ps1 -OutputFile D:\hashes\$env:COMPUTERNAME.csv -GroupTag 'HYB-HQ'
```
Merge many files into one import file:
```powershell
Get-ChildItem D:\hashes\*.csv | ForEach-Object { Import-Csv $_ } | Export-Csv D:\hashes\all.csv -NoTypeInformation
```

### Phase 2 — Import and assign
**Portal:** Intune → Devices → Windows → Enrollment → Devices → **Import** → `all.csv`.

**Graph (app registration with `DeviceManagementServiceConfig.ReadWrite.All` application permission):**
```powershell
.\Import-AutopilotDevices.ps1 -CsvPath D:\hashes\all.csv -TenantId <tenant-guid> -ClientId <app-id> -ClientSecret (Read-Host -AsSecureString)
```
Then confirm the device is in the profile's assigned group and **Profile status = Assigned** before you power it on.

### Phase 3 — Fix devices that don't get a profile
Work down this list (details in [Findings](#7-findings--exceptions)):
1. Profile shows *Assigned* in Intune? If not, fix group membership/tag first.
2. Device has internet at OOBE, DNS resolves the Autopilot service, no SSL inspection on it.
3. Time is correct.
4. Device was registered with the hash of the **current** hardware (motherboard swaps change it).
5. Edition/OEM history: a device downgraded or re-imaged from another OS may need a clean reinstall from Windows media.
6. Reset and retry: `systemreset -cleanpc` (or Intune Autopilot reset) and boot to OOBE again.

### Phase 4 — Manual hybrid join fallback
For batches that must go out before Autopilot is fixed. Bench steps: [`docs/entry-level-hybrid-join-runbook.md`](docs/entry-level-hybrid-join-runbook.md).
1. Complete OOBE with a local admin account, join the domain (`sysdm.cpl` or `Add-Computer`), reboot, sign in as a domain admin.
2. Run the fallback script on the device:
   ```powershell
   .\Invoke-HybridJoinFallback.ps1 -TargetOU 'OU=Intune Pilot,OU=Machines,DC=corp,DC=example,DC=com' `
       -DomainController dc01.corp.example.com -SyncServer aadc01.corp.example.com -WaitMinutes 4
   ```
   It moves the computer object to the synced OU, runs `Start-ADSyncSyncCycle -PolicyType Delta` on the Entra Connect server, triggers the Automatic-Device-Join task, waits, re-runs it, then starts MDM auto-enrollment and prints `dsregcmd /status` and the enrollment state.
3. Have the **user** sign in once the device shows `AzureAdJoined : YES`; MDM enrollment completes with the user's token (MDM user scope must include them).

---

## 5. Validation & testing
| Test | Expected |
|---|---|
| Intune → Autopilot devices | Device present, group tag set, profile *Assigned* |
| OOBE | Company branding and sign-in page; ESP runs |
| `dsregcmd /status` (hybrid) | `AzureAdJoined : YES`, `DomainJoined : YES`, `AzureAdPrt : YES` after user sign-in |
| Intune → Devices | Device listed, *Managed by Intune*, compliant |
| Event Viewer → DeviceManagement-Enterprise-Diagnostics-Provider → Admin | No 76/90 enrollment errors |

---

## 6. Rollback
- Wrong tag/profile: change the group tag in Intune, wait for the profile to reassign, reset the device.
- Fallback script: move the computer object back, `dsregcmd /leave` if needed, and remove the Intune/Entra device records before trying Autopilot again.
- Delete an Autopilot registration only after the Intune and Entra device objects are removed.

---

## 7. Findings & exceptions
| # | Symptom | Cause | Fix |
|---|---|---|---|
| F1 | Profile *Assigned* in Intune, device says **"This is not an Autopilot device"** | Device had been downgraded/re-imaged from another OS; edition and OEM activation history didn't match | Clean install from current Windows media, then OOBE; confirm with `Test-AutopilotReadiness.ps1` |
| F2 | `Autopilot downloader failed to download profile ... HRESULT = 0x80072EE7` / `0x80072EE2` | Name resolution / timeout to the Autopilot service at OOBE even though general browsing worked | Check DNS for the Autopilot endpoints, proxy/SSL inspection bypass, and time; retry on a clean network |
| F3 | Graph upload failed with an expired token | Device/jump box clock was off | Script checks clock skew and stops; sync time first (`w32tm /resync`) |
| F4 | Hybrid fallback: device showed **Hybrid joined** but *Registered: Pending* | Computer object not yet synced / join task not re-run | Script runs delta sync, waits, and re-triggers the join |
| F5 | Hybrid joined but **not MDM enrolled**; `DmGetAadUserTokenFailure ... 0xCAA2000C` | Enrollment tried before a user with a valid token signed in (or the token needed interaction, e.g. MFA) | Let the assigned user sign in, then re-run auto-enrollment; confirm MDM user scope and Conditional Access exclusions for enrollment |
| F6 | Device encryption didn't start: "Hardware Security Test Interface failed and device is not Modern Standby, Un-allowed DMA capable bus/device(s) detected" | Hardware doesn't meet automatic device encryption requirements | Use an Intune BitLocker policy (silent encryption with TPM) instead of relying on automatic device encryption |

**Exception:** devices that must ship before the Autopilot issue is fixed use the manual hybrid join runbook and are tracked in a separate list for re-provisioning later.

---

## 8. Lessons learned
1. Check **Profile status = Assigned** before a device is unboxed; most "Autopilot didn't work" tickets start there.
2. Time and DNS at OOBE matter more than they look.
3. A downgraded or cross-imaged device needs a clean install, not repeated resets.
4. Keep a scripted fallback so a bad week for Autopilot doesn't stop deliveries.

## 9. Close-out
- [ ] Hash import files archived (they contain hardware identifiers, store securely)
- [ ] Group tags and profile assignments documented
- [ ] App registration secret for the import script removed or rotated
- [ ] Fallback-joined devices listed for future re-provisioning

## Symptoms and error messages this guide helps with

If you searched for one of these, you're in the right place:

- **Autopilot profile status shows "Not assigned"**: The device isn't in a group the deployment profile is assigned to, or the group is assigned with no members.
- **Error `0x80180014` during Autopilot or Intune enrollment**: Enrollment is blocked, often by device platform restrictions or a device that was deleted but not re-registered.
- **Error `0x800705b4` or `0x80070774` during Hybrid Azure AD / Entra hybrid join Autopilot**: Timeout reaching a domain controller, or the Intune Connector for Active Directory can't create the computer object.
- **How to get the hardware hash with `Get-WindowsAutopilotInfo` and import it with Microsoft Graph**: Scripted collection and import steps.
- **Hybrid join stuck at "Pending" / device not enrolling in Intune**: The manual hybrid join and enrollment fallback in this guide.

## References
**Microsoft Learn**
- [Manually register devices with Windows Autopilot](https://learn.microsoft.com/autopilot/add-devices)
- [Windows Autopilot: hybrid join](https://learn.microsoft.com/autopilot/windows-autopilot-hybrid) · [Deployment profiles](https://learn.microsoft.com/autopilot/profiles)
- [Windows Autopilot troubleshooting FAQ](https://learn.microsoft.com/autopilot/troubleshooting-faq) · [Networking requirements](https://learn.microsoft.com/autopilot/requirements)
- [Create importedWindowsAutopilotDeviceIdentity (Graph)](https://learn.microsoft.com/graph/api/intune-enrollment-importedwindowsautopilotdeviceidentity-create)
- [Troubleshoot devices with dsregcmd](https://learn.microsoft.com/entra/identity/devices/troubleshoot-device-dsregcmd)
- [Configure Microsoft Entra hybrid join](https://learn.microsoft.com/entra/identity/devices/how-to-hybrid-join)
- [Entra Connect Sync: filtering by OU](https://learn.microsoft.com/entra/identity/hybrid/connect/how-to-connect-sync-configure-filtering)
- [Enroll a Windows device automatically using Group Policy](https://learn.microsoft.com/windows/client-management/enroll-a-windows-10-device-automatically-using-group-policy)
