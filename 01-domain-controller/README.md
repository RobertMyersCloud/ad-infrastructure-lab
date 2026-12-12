# 01: Domain controller

DC01 promoted to the first domain controller of a new forest, `lab.internal`, then checked until every warning was either fixed or explained.

`.internal` is the top-level domain reserved for private networks, so the domain name can never collide with a real one on the internet.

## Checks before promotion

I checked the server's state through the QEMU guest agent from the Proxmox host, before opening a console. [`dc01-pre-promotion-checks.txt`](evidence/dc01-pre-promotion-checks.txt)

| Check | Result |
|---|---|
| Hostname | DC01 |
| IPv4 | 10.10.20.20/24, static |
| Gateway | 10.10.20.1 |
| DNS servers | `fec0:0:0:ffff::1-3` only |

Those `fec0` entries are what Windows shows when no DNS server is configured at all, so the server had no working DNS. That mattered sooner than I expected.

## Remote access

The Proxmox console can't paste, so I enabled RDP. The first attempt failed with no error. I'd typed the registry value as `fDentTSConnections`, and `Set-ItemProperty` silently created a new, meaningless value instead of changing `fDenyTSConnections`. RDP stayed blocked. I fixed the name, read the value back, and removed the stray one. Since then I don't count silence from a command as proof it worked; I read the result back.

## Promotion, attempt one: a reboot that wasn't promotion

I installed the AD DS role and ran `Test-ADDSForestInstallation`, which passed. Then I ran `Install-ADDSForest` with `-NoRebootOnCompletion`, and the server shut down partway through anyway.

After it came back:

| Check | Result |
|---|---|
| `whoami` | `dc01\administrator` (local account, so no domain existed) |
| Domain role | 2 (standalone server) |
| DNS Server service | not installed |

Promotion hadn't finished. The System log said why:

> The process C:\WINDOWS\system32\wlms\wlms.exe … has initiated the shutdown … The license period for this installation of Windows has expired.

`wlms.exe` is the license monitor. A Server evaluation has to activate online within its grace period; this one never could, because it had no DNS server. The grace period had run out, and Windows had been shutting the server down about once an hour since. `slmgr /dlv` confirmed it: *Notification, 0xC004F009 (grace time expired)*, with one rearm left.

I fixed it with a real activation rather than spending the last rearm:

1. Proved the network path by IP, with no DNS involved: TCP 443 to 1.1.1.1 succeeded.
2. Set 1.1.1.1 as a temporary DNS server and confirmed the activation host resolved.
3. Ran `slmgr /ato`: *Product activated successfully*. `slmgr /dlv` then showed *Licensed, 180 days*.

Then I took a new snapshot. The earlier pre-promotion snapshot still had the expired license, so it was no longer a safe place to roll back to.

[`dc01-license-shutdown.txt`](evidence/dc01-license-shutdown.txt)

## Promotion, attempt two

```powershell
Install-ADDSForest -DomainName "lab.internal" -DomainNetbiosName "LAB" -InstallDns -NoRebootOnCompletion
```

It finished with `Status: Success`. I stopped the transcript, then restarted. Afterward I signed in as `LAB\Administrator`, the domain role read **5** (primary domain controller), and NTDS, ADWS and DNS were all running. [`dc01-promotion.txt`](evidence/dc01-promotion.txt)

## Verification

All results are in [`dc01-verification.txt`](evidence/dc01-verification.txt).

**Domain.** `lab.internal` / `LAB`, functional level `Windows2025Domain`. DC01 holds the PDC Emulator, RID Master and Infrastructure Master roles.

**DNS client.** Promotion left the server pointing only at 127.0.0.1. I set it to its own address first and loopback second (10.10.20.20, 127.0.0.1), so the DC registers its records through the same path its clients use. The temporary 1.1.1.1 moved to where a public resolver belongs: the DNS server's forwarder, with root hints as the fallback.

**DC locator.** `_ldap._tcp.dc._msdcs.lab.internal` resolves to `dc01.lab.internal` on port 389, at 10.10.20.20. That's the record every machine uses to find a domain controller.

**dcdiag.** 26 of 28 tests passed, including Connectivity, Advertising, SysVolCheck, NetLogons, RidManager, Services and LocatorCheck. I read the details of the two failures instead of assuming they were noise. [`dcdiag-dfsr-systemlog.txt`](evidence/dcdiag-dfsr-systemlog.txt)

| Failed test | What it found | Outcome |
|---|---|---|
| DFSREvent | DFS Replication errors 1202 and 6016: "domain does not exist" | All logged before the domain existed, or in the first seconds of boot. SYSVOL and NETLOGON are both shared, which only happens after DFSR finishes initializing |
| SystemLog | RID allocator errors at first boot | The RID pool was allocated by the time I checked: DC01 holds 1100–1599 with nothing used yet, and `RidManager` passes |
| SystemLog | Write cache disabled on the disk | Intentional. AD DS turns off write caching on the disk that holds its database |
| SystemLog | NTLM in use | My RDP session. I connected by IP, and Kerberos needs a name |
| SystemLog | **No time source for the PDC emulator** | **A real problem, fixed below** |

## Time

DC01 is the PDC emulator of the forest root, the top of the domain's time hierarchy, and it was keeping time from its own clock: `w32tm /query /source` returned `Local CMOS Clock`. Kerberos rejects tickets more than five minutes out of sync, so every machine in the domain depends on this one clock being right.

```powershell
w32tm /config /manualpeerlist:"time.cloudflare.com,0x8 time.windows.com,0x8" /syncfromflags:manual /reliable:yes /update
w32tm /resync /rediscover
```

The sync worked (stratum 4 from Cloudflare), and that also proved NTP gets out through the firewall. But the sync time read two hours behind my clock. The server's time zone was Pacific, and its clock had been running two hours fast: Proxmox gives Windows a hardware clock in the host's local time (Central), and Windows had read it as Pacific. The sync fixed the actual time, and I set the time zone to Central so the logs read correctly.

A two-hour error is well past Kerberos's five-minute limit, and nothing had flagged it, because there were no other domain machines yet to disagree with the DC's clock. One side effect: event times logged before the fix are two hours off in absolute terms, though correct relative to each other.

## Snapshots

| Snapshot | State |
|---|---|
| `pre-promotion-activated` | Activated, AD DS role installed, before promotion |
| `dc-verified` | Promoted and verified, with DNS and time configured |
