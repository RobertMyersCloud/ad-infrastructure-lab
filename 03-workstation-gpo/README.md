# 03: Workstation, Group Policy and Windows LAPS

A Windows 11 workstation, WS01, joined to `lab.internal` and placed in the Workstations OU. A domain password and lockout policy, a workstation baseline GPO, and Windows LAPS managing the workstation's local administrator password, with the password backed up to AD, encrypted, and readable only by Domain Admins.

## WS01: clean install

WS01 already existed from an earlier build. I took a snapshot first (`pre-reinstall`) and reinstalled it from the Windows 11 Enterprise evaluation ISO, so nothing from the old build could affect this phase. [`ws01-prechecks.txt`](evidence/ws01-prechecks.txt)

- The disk and network are VirtIO, so Setup needed the `vioscsi` and `NetKVM` drivers loaded from the virtio-win ISO before it could see the disk.
- The local account created during Setup is `localadmin`. Later in this phase it's the account LAPS manages.

Two things after install were wrong and were found by checking, not by being told. [`ws01-install.txt`](evidence/ws01-install.txt)

- **The clock.** The DHCP lease showed as obtained in 1890 and expired minutes after it was granted. The cause was the same as on DC01: Windows defaulted to Pacific time on a hypervisor clock running on Central, and internet time corrected it mid-setup. Fixed with `Set-TimeZone`.
- **The "license expired" watermark.** `slmgr /dlv` showed the evaluation as Licensed with 90 days remaining. The watermark was left over from the same clock jump.

## Joining the domain

DHCP gave WS01 the router as its DNS server, and the router knows nothing about `lab.internal`. A domain join starts with a DNS lookup for the domain controller's SRV record, so I pointed WS01's DNS at DC01 and ran that same lookup from WS01 first. It returned `dc01.lab.internal` on port 389. [`ws01-domain-join.txt`](evidence/ws01-domain-join.txt)

Setting DNS by hand works for one machine. For a fleet, the right fix is DHCP option 006 pointing clients at the DC, which I'll revisit when the lab has more than one workstation.

`Add-Computer` renamed the machine, joined it, and placed it **directly in the Workstations OU** instead of the default Computers container, so the workstation GPOs apply from the first boot.

| Check | Result |
|---|---|
| Computer object | `CN=WS01,OU=Workstations,OU=Computers,OU=Ghost,DC=lab,DC=internal` |
| `PartOfDomain` | True |
| `Test-ComputerSecureChannel` | True |
| Time source | `DC01.lab.internal` |
| Domain sign-in | `lab\administrator` |

## Domain password and lockout policy

The defaults allowed 7-character passwords and **never locked an account**, however many wrong passwords it was given. I set the policy to CIS-aligned values and read it back. [`password-policy.txt`](evidence/password-policy.txt)

| Setting | Before | After |
|---|---|---|
| Minimum length | 7 | 14 |
| Maximum age | 42 days | 365 days |
| Lockout threshold | 0 (never) | 5 attempts |
| Lockout duration | 10 min | 15 min |
| Observation window | 10 min | 15 min |
| Complexity / history / minimum age | On / 24 / 1 day | unchanged |

## WS-Baseline GPO

One GPO, linked to the Workstations OU only, so it never reaches the domain controller. [`ws-baseline-gpo.txt`](evidence/ws-baseline-gpo.txt)

| Setting | Value |
|---|---|
| Lock after inactivity | 900 seconds (15 minutes) |
| Hide the last signed-in user | On |
| Logon banner | "Ghost Accounting - Authorized Use Only" |

`gpresult` on WS01 shows WS-Baseline applied from DC01, and WS01's own registry holds all four values. [`ws01-gpresult.txt`](evidence/ws01-gpresult.txt)

![Logon banner on WS01](evidence/ws01-logon-banner.png)

## Windows LAPS

Every workstation built from the same image tends to share one local administrator password. Steal it from one machine and you can sign in to all of them. LAPS gives each machine its own random password, rotates it, and stores it in AD where only authorized admins can read it.

### Setup, in order

1. **Snapshot DC01, then extend the schema.** A schema change can't be undone, so the `pre-laps-schema` snapshot came first. `Update-LapsADSchema` added 7 attributes, the extended right for encrypted passwords, and the attributes to the computer class. [`laps-schema.txt`](evidence/laps-schema.txt)
2. **Let workstations write their own password.** `Set-LapsADComputerSelfPermission` on the Workstations OU lets each computer object write the LAPS attributes on itself and nowhere else. [`laps-self-permission.txt`](evidence/laps-self-permission.txt)
3. **Check the target account before naming it.** If the account named in the policy doesn't exist, LAPS logs an error and rotates nothing. On WS01, the built-in Administrator (-500) is disabled, and `localadmin` (-1001) is enabled and a member of the local Administrators group. [`ws01-local-accounts.txt`](evidence/ws01-local-accounts.txt)
4. **Create a separate GPO, WS-LAPS,** linked to Workstations, so LAPS can be changed or unlinked without touching the baseline. Read back from the GPO: [`laps-gpo.txt`](evidence/laps-gpo.txt)

| Setting | Value | Why |
|---|---|---|
| Backup directory | 2 (Active Directory) | WS01 is on-premises AD only, with no Entra ID |
| Managed account | `localadmin` | The built-in Administrator is disabled |
| Length | 20 | Above the 14-character domain minimum; nobody types it from memory |
| Complexity | 4 (upper, lower, numbers, specials) | The strongest of the classic modes |
| Age | 30 days | The Windows default and the CIS maximum |

### Did it reach WS01, and did it run?

After `gpupdate /force`, WS01's registry held the same five values as the GPO. [`ws01-laps-apply.txt`](evidence/ws01-laps-apply.txt)

The LAPS event log shows when the rotation happened. [`ws01-laps-eventlog.txt`](evidence/ws01-laps-eventlog.txt)

| Time | Events | Meaning |
|---|---|---|
| 4:32:54 | 10024 | Hourly cycle; the policy hadn't reached WS01 yet |
| 4:35:43 | 10054, 10015, **10018**, **10020** | `gpupdate` triggered processing; the password was written to **AD first**, then to the local account (RID 0x3E9 = 1001) |
| 4:41:29 | 10053, 10016 | My manual `Invoke-LapsPolicyProcessing`: "does not need to be updated" |

The rotation happened on the policy refresh, not on the manual command I expected to trigger it. The second run correctly did nothing, because the password was six minutes old with a 30-day age.

The order matters. LAPS only changes the local password after AD has accepted the new one, so the machine can never end up with a password that no one else knows.

### Proof

From DC01, without `-AsPlainText`, so the password stays a SecureString and never appears in output or screenshots. [`laps-ad-password.txt`](evidence/laps-ad-password.txt)

| Field | Value |
|---|---|
| Account | `localadmin` |
| Updated | 12/12/2026 4:35:43 PM, matching event 10018 |
| Expires | 1/11/2027 4:35:43 PM, 30 days later |
| Source | `EncryptedPassword` |
| Decryption | Success, authorized decryptor `LAB\Domain Admins` |

On WS01, the password created during Setup was checked against the local account database and **rejected** (`False`).

Two settings I didn't configure showed up in the policy event:
- **Encryption is on by default.** At domain functional level 2016 and above, Windows LAPS encrypts the stored password. Legacy LAPS stored it in clear text, protected only by permissions.
- **Post-authentication actions are on.** When someone signs in with the LAPS password, it's reset and the session is logged off after a 24-hour grace period.

## Mistakes worth recording

- **I ran a WS01 command on DC01.** Both RDP windows show `PS C:\Users\Administrator>`. `Get-LocalUser` on a domain controller returns domain accounts (krbtgt, DC01$, every user), because a DC has no local account database of its own. The output was obviously wrong, so it wasn't filed. Now every per-machine step starts with `hostname`.
- **"Completed successfully" isn't proof.** `gpupdate`, `Set-GPRegistryValue` and `Invoke-LapsPolicyProcessing` all report success, or nothing at all, without showing the result. Each was followed by a readback: the GPO contents on DC01, the registry on WS01, the LAPS event log, and AD itself.

## Snapshots

| VM | Snapshot | State |
|---|---|---|
| WS01 (111) | `pre-reinstall` | The old build, before the clean install |
| DC01 (110) | `pre-laps-schema` | Password policy, WS-Baseline and the WS01 join done; before the schema change |
| DC01 (110) | `phase03-done` | End of phase 03, the known-good point before phase 04 |
| WS01 (111) | `phase03-done` | End of phase 03, the known-good point before phase 04 |

The thin pool went from 13.12% to 19.24% used across this phase, with metadata at 1.08%. [`phase03-snapshots.txt`](evidence/phase03-snapshots.txt)
