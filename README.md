# AD Infrastructure Lab

A Windows Server 2025 Active Directory domain, `lab.internal`, built on my own Proxmox host. Every phase is recorded as I did it: the command output, what went wrong, how I found the cause, and how I proved the fix.

| Phase | What it covers |
|---|---|
| [00 Lab layout](00-lab-layout/) | The Proxmox host, its VMs, a storage capacity check, and resetting DC01 to a known point before the build |
| [01 Domain controller](01-domain-controller/) | Promoting DC01 to the first DC of a new forest, and verifying DNS, dcdiag, SYSVOL, the RID pool and the time source |
| [02 Directory structure](02-directory-structure/) | OUs, groups, users and a separate admin account, built by a PowerShell script from a CSV that is safe to rerun |

## Problems found along the way

- **A promotion that "rebooted on its own."** The event log showed it was the license monitor shutting down an evaluation that had never activated, because the server had no DNS server to reach the activation service. Fixed by activating online. ([01](01-domain-controller/#promotion-attempt-one-a-reboot-that-wasnt-promotion))
- **A registry change that reported success and did nothing.** A typo in a value name created a new value instead of changing the real one. Found by reading the setting back. ([01](01-domain-controller/#remote-access))
- **A script that reported success on accounts it had failed to create.** A rejected password left 11 disabled, half-built accounts behind green "created" messages. Fixed so a failure stops the run and cleans up after itself. ([02](02-directory-structure/#first-run-the-script-said-created-and-it-wasnt-true))
- **A domain controller two hours off from real time, with nothing flagging it.** Found while giving the PDC emulator an external time source. ([01](01-domain-controller/#time))

## Environment

| | |
|---|---|
| Hypervisor | Proxmox VE (yoda), LVM-thin storage |
| Network | Lab LAN 10.10.20.0/24 behind a TP-Link ER605 |
| DC01 | Windows Server 2025 Standard (evaluation), 10.10.20.20 |
| Domain | `lab.internal` (NetBIOS `LAB`), Windows Server 2025 functional level |

Evidence is plain command output in each phase's `evidence/` folder. MAC addresses, license IDs and other machine-unique values are masked; unmasked originals stay local.
