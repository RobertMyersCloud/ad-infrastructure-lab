# AD Infrastructure Lab

A Windows Server 2025 Active Directory domain, `lab.internal`, built on my own Proxmox host. Every phase is recorded as I did it: the command output, what went wrong, how I found the cause, and how I proved the fix.

| Phase | What it covers |
|---|---|
| [00 Lab layout](00-lab-layout/) | The Proxmox host, its VMs, a storage capacity check, and resetting DC01 to a known point before the build |
| [01 Domain controller](01-domain-controller/) | Promoting DC01 to the first DC of a new forest, and verifying DNS, dcdiag, SYSVOL, the RID pool and the time source |
| [02 Directory structure](02-directory-structure/) | OUs, groups, users and a separate admin account, built by a PowerShell script from a CSV that is safe to rerun |
| [03 Workstation, Group Policy and LAPS](03-workstation-gpo/) | A Windows 11 workstation joined into its OU, a CIS-aligned password and lockout policy, a workstation baseline GPO, and Windows LAPS rotating the local admin password into AD, encrypted |
| [04 Break and fix](04-break-fix/) | An account lockout traced to its source machine, a GPO silently filtered out by its permissions, and DC locator records deleted from DNS |
| [05 Backup and restore](05-backup-restore/) | A user, an OU with its users, and a GPO deleted and restored, each checked identical to a reading taken before the delete, including SIDs, group memberships, links and permissions |

## Problems found along the way

- **A promotion that "rebooted on its own."** The event log showed it was the license monitor shutting down an evaluation that had never activated, because the server had no DNS server to reach the activation service. Fixed by activating online. ([01](01-domain-controller/#promotion-attempt-one-a-reboot-that-wasnt-promotion))
- **A registry change that reported success and did nothing.** A typo in a value name created a new value instead of changing the real one. Found by reading the setting back. ([01](01-domain-controller/#remote-access))
- **A script that reported success on accounts it had failed to create.** A rejected password left 11 disabled, half-built accounts behind green "created" messages. Fixed so a failure stops the run and cleans up after itself. ([02](02-directory-structure/#first-run-the-script-said-created-and-it-wasnt-true))
- **A domain controller two hours off from real time, with nothing flagging it.** Found while giving the PDC emulator an external time source. ([01](01-domain-controller/#time))
- **A domain that never locked an account,** however many wrong passwords it was given. The default lockout threshold was 0. Set to 5 attempts, with a 14-character minimum length. ([03](03-workstation-gpo/#domain-password-and-lockout-policy))
- **A lockout traced to its source machine.** Failure auditing was off, so it was turned on before the test. Event 4740 named the source machine, and the 4771 events gave the exact timeline. ([04](04-break-fix/#break-1-account-lockout))
- **A GPO that stopped applying while everything reported success.** gpupdate said "completed successfully", and the GPO's version number never changed. gpresult's "Unknown Reason" pointed at its permissions. ([04](04-break-fix/#break-2-a-gpo-that-silently-stops-applying))
- **A DNS break that didn't break.** The DC re-registered its deleted records within the hour, and a joined workstation kept finding its DC anyway. Netlogon's debug log showed how. ([04](04-break-fix/#break-3-the-domain-controller-disappears-from-dns))
- **A GPO restore that looked complete and applied to nothing.** `Restore-GPO` brought back the settings, permissions and original ID, but not the link, which lives on the OU. ([05](05-backup-restore/#restore-3-a-deleted-gpo))
- **Name collisions in the Recycle Bin.** Phase 02's half-built accounts share names with the real ones, so every user restore was done by GUID. ([05](05-backup-restore/#restore-1-a-deleted-user))
- **A password rotation that happened before I asked for it.** The LAPS event log showed the policy refresh had already rotated the password, and my manual trigger correctly did nothing. ([03](03-workstation-gpo/#did-it-reach-ws01-and-did-it-run))

## Environment

| | |
|---|---|
| Hypervisor | Proxmox VE (yoda), LVM-thin storage |
| Network | Lab LAN 10.10.20.0/24 behind a TP-Link ER605 |
| DC01 | Windows Server 2025 Standard (evaluation), 10.10.20.20 |
| WS01 | Windows 11 Enterprise (evaluation), DHCP, Workstations OU |
| Domain | `lab.internal` (NetBIOS `LAB`), Windows Server 2025 functional level |

Evidence is plain command output in each phase's `evidence/` folder. MAC addresses, license IDs and other machine-unique values are masked; unmasked originals stay local.
