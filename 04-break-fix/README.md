# 04: Break and fix

Three things broken on purpose, each in a way that happens in real domains, then diagnosed from logs and readbacks, not guesses, and fixed. Both VMs had a `phase03-done` snapshot as the rollback point. Not all three went the way I predicted. Where I was wrong, it's recorded.

## Support case summaries (lab)

These are technician-style closeouts of controlled tests, not production tickets. The detailed timeline and evidence remain below.

**Account locked out**
- Impact/symptom: The test user could not sign in after the fifth wrong password on WS01.
- Checks: Enabled failure auditing, used 4740 to identify WS01 and 4771 to reconstruct the attempts; checked that retries had stopped.
- Action/verification: Unlocked the account without resetting its password. `LockedOut` returned to false and `badPwdCount` to 0. A successful user sign-in after the unlock is not recorded here.
- Example user update: “The account is unlocked. I found the failed attempts coming from WS01; please retry sign-in and report any new lockout.”

**Workstation policy stopped applying**
- Impact/symptom: WS01 lost the screen-lock, hide-last-user and logon-banner settings, although `gpupdate` reported success.
- Checks: `gpresult` showed WS-Baseline filtered out; the GPO had lost Authenticated Users / Apply permission.
- Action/verification: Restored the permission, refreshed policy on WS01, then verified the GPO applied and all three registry values returned.
- Example user update: “The workstation policy is applying again and its settings are present. Please report if the sign-in screen or lock behavior changes.”

| | Break | How it was found | Fix |
|---|---|---|---|
| 1 | A user locked out | Event 4740 on the PDC named the source machine; 4771s gave every attempt | Unlock after confirming the source |
| 2 | A linked GPO silently stops applying | gpresult: "Not Applied (Unknown Reason)"; GPO permissions | Restore Authenticated Users / Apply |
| 3 | The DC's locator records deleted from DNS | DNS and the DC locator disagreed; Netlogon debug log | DC01 re-registered them itself; `nltest /dsregdns` |

## Break 1: account lockout

**Before breaking anything, I checked the logging.** DC01 audited only *successful* Kerberos and NTLM sign-ins. A lockout (4740) would still be recorded, but none of the wrong passwords behind it. I turned on failure auditing for both and read the setting back. [`01`](evidence/01-lockout-audit-before.txt), [`02`](evidence/02-lockout-audit-enable.txt)

Then I recorded mhale's state, entered wrong passwords at WS01's console, and the account locked at the fifth, matching the threshold set in phase 03. [`03`](evidence/03-lockout-baseline.txt), [`04`](evidence/04-lockout-result.txt)

![Locked-out message on WS01](evidence/ws01-mhale-locked-out.png)

**Finding the source.** On the PDC emulator, event 4740 named the account and the **Caller Computer: WS01**. The Subject field (`DC01$`) is the DC recording the event, not the culprit. [`05`](evidence/05-lockout-4740.txt)

**The full timeline,** from the failure auditing turned on earlier: [`06`](evidence/06-lockout-attempts.txt)

| Time | Code | Meaning |
|---|---|---|
| 10:52:32 → 10:52:50 | 0x18 ×5 | Wrong password, about 4–5 s apart (the Windows 11 sign-in delay). The fifth is the lockout. |
| 10:52:54 | 0x12 | A sixth attempt against an already-locked account |

All six came from WS01's address. In a real ticket, a steady stream of 0x12 after a lockout is the sign of a device retrying saved credentials. It has to be found before unlocking, or the account locks again.

**Fix:** with the source known and nothing still retrying, `Unlock-ADAccount`. No password reset, because wrong guesses don't expose the real password. [`07`](evidence/07-lockout-fix.txt)

| | Before | Locked | Fixed |
|---|---|---|---|
| LockedOut | False | True | False |
| badPwdCount | 0 | 5 | 0 |

AD's `LastBadPasswordAttempt` stayed at 10:52:50, not 10:52:54. The sixth attempt was rejected because the account was locked, not because the password was wrong, so it didn't count. The event log is the complete record; the attribute isn't.

## Break 2: a GPO that silently stops applying

The break: remove **Authenticated Users** from WS-Baseline's permissions. That's a common mistake when someone tries to scope a GPO to a group. [`08`](evidence/08-gpo-permissions-before.txt), [`09`](evidence/09-gpo-break.txt)

Windows warned first, citing KB 3163622, the 2016 change (MS16-072) that made *computers*, not users, read GPOs. Since then, removing Authenticated Users without giving computers Read breaks the GPO.

**What made it hard to spot:**
- The link and the settings were untouched. The GPO's **version stayed at 4**, so a "what changed?" check that compares versions finds nothing. Its modification *time* did record the change.
- On WS01, `gpupdate` reported **"completed successfully"**, word for word as before.

**Diagnosis on WS01:** [`10`](evidence/10-gpo-symptom.txt)
- gpresult moved WS-Baseline from Applied to filtered out, with **"Not Applied (Unknown Reason)"**. WS01 couldn't read the GPO, so it couldn't read its permissions to say why. On a linked GPO, that reason points at permissions.
- The registry showed the effect: the screen lock, hide-last-user and logon banner values were all gone.

**Fix:** restore Authenticated Users / GpoApply, then read it back. The permissions matched the "before" table row for row. [`11`](evidence/11-gpo-fix.txt)

If the goal had really been to limit the GPO to certain machines, the right pattern since 2016 is to leave Read for Authenticated Users (or give it to Domain Computers) and grant Apply only to a group of the target computers.

**Verification:** WS01 recovered only on its next policy refresh, not when the permission was restored on the DC. A registry read before `gpupdate` was still empty. [`12`](evidence/12-gpo-verified.txt)

| | Before | Broken | Fixed |
|---|---|---|---|
| gpresult | WS-Baseline applied | Filtered out (Unknown Reason) | WS-Baseline applied |
| Registry | 900 / 1 / banner | empty | 900 / 1 / banner |

## Break 3: the domain controller disappears from DNS

**The plan** was to delete the SRV records clients use to find a DC, and watch WS01 lose the domain.

**First, find which records matter.** There are two: the site record, which the locator tries first, and the generic DC record. Deleting only the one phase 03 resolved would have left the site record to keep everything working. A third record, for the PDC, also matched the search and was left alone. [`13`](evidence/13-dns-baseline.txt), [`14`](evidence/14-dns-records-before.txt), [`15`](evidence/15-dns-break.txt)

**What actually happened:** [`16`](evidence/16-dns-symptom.txt)
- `Resolve-DnsName` on WS01: **"DNS name does not exist."** The break worked at the DNS level.
- `nltest /dsgetdc /force`: **still found DC01.** I predicted `ERROR_NO_SUCH_DOMAIN`, and I was wrong.

**Netlogon debug logging** showed why. The locator made **no SRV query at all** (`SrvCount=0`) and sent a UDP LDAP ping straight to 10.10.20.20, the DC it already knew. I predicted a Netlogon restart would make it forget. It didn't, and I couldn't prove where the address was kept.

**The next day,** after rebooting WS01, the locator logged `SrvCount=1`. The records were back. Their DNS timestamps (rounded to the hour) put the re-registration within the hour of the delete. **DC01's Netlogon service had re-registered its own records**; the exact trigger wasn't captured. [`17`](evidence/17-dns-after-reboot.txt)

**Fix:** `nltest /dsregdns`, the documented way to make a DC register its records now. It succeeded, which also proves DC01 can write to its own DNS. Then Netlogon debug logging was turned off again. [`18`](evidence/18-dns-fix.txt)

**What this break taught, which wasn't what I set out to show:**
- Deleted SRV records don't stay deleted. A DC puts them back. A missing-records problem that *persists* means something is stopping registration: the DC's DNS client pointing elsewhere, dynamic updates off, or a firewall.
- A joined Windows 11 machine kept finding its DC through the outage, using an address it already knew. DNS problems like this often show up later, on new joins or fresh machines, not on the machines already running.
- DNS and the DC locator can disagree at the same moment. Checking both is how you tell a DNS problem from a DC-location problem.

## Mistakes worth recording

[`mistakes.txt`](evidence/mistakes.txt)

- **Commands run on the wrong machine, twice.** Both machines show `PS C:\Users\Administrator>`. The fix was to put the computer name in the prompt: `function prompt { "[$env:COMPUTERNAME] PS $($PWD.Path)> " }`. It doesn't survive a reboot, so it goes into every new window.
- **A sign-in that kept failing wasn't a password problem.** DC01 had no failed-password events, so the attempts weren't reaching the domain. WS01's own event 4625, read from the hypervisor through the guest agent without signing in, showed the username arriving misspelled or with no domain. SubStatus **0xC0000064** means no such user; **0xC000006A** means the user exists and the password is wrong. The domain admin password was then reset from the existing DC01 session and saved in a password manager.

## Lasting changes from this phase

| Change | Why it stays |
|---|---|
| Failure auditing for Kerberos and NTLM sign-ins on DC01 | Without it, a lockout has no timeline. Set locally here; in production it belongs in the Default Domain Controllers Policy so every DC gets it. |
| New domain Administrator password | Stored in a password manager |

Everything else was restored and verified: mhale unlocked, WS-Baseline permissions, DC01's SRV records, and Netlogon debug logging off.

## Snapshots

Both VMs have a new `phase04-done` snapshot. Rolling DC01 back to `phase03-done` would now undo the audit change and bring back the old Administrator password, so each phase gets its own rollback point. The thin pool went from 19.24% to 20.21% used, with metadata at 1.22%. [`phase04-snapshots.txt`](evidence/phase04-snapshots.txt)
