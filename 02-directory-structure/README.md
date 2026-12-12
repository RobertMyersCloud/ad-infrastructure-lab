# 02: Directory structure

An empty domain turned into a small company's directory, Ghost Accounting, built by a PowerShell script from a CSV rather than by hand in the console.

## Design

```
lab.internal
└── Ghost
    ├── Users
    │   ├── Accounting
    │   ├── IT
    │   └── Management
    ├── Admins
    ├── Groups
    ├── Computers
    │   ├── Workstations
    │   └── Servers
    ├── Service Accounts
    └── Disabled
```

- **Everything sits under one company OU.** The domain's default containers stay as they are, and Group Policy can be targeted precisely.
- **People and computers are in separate OUs,** so user policies and machine policies link to different places.
- **Admin accounts are separate from everyday accounts.** Sam Patel works as `spatel` and administers as `spatel.adm`; only the `.adm` account is in Domain Admins.
- **Access goes to groups, not people.** Each department has a global group (`GG-Accounting`, `GG-IT`, `GG-Management`), plus `GG-AllStaff`.
- **No passwords in the CSV.** The script prompts for an initial user password and a separate admin password, and every account must change its password at first sign-in.

## Before building

I turned on the **AD Recycle Bin** first. It only protects objects deleted after it's enabled, and it can't be turned off, so it belongs at the start. [`recycle-bin.txt`](evidence/recycle-bin.txt)

Baseline: one OU (Domain Controllers), three accounts (Administrator, Guest, krbtgt) and 49 groups. [`directory-before.txt`](evidence/directory-before.txt)

## The script

[`New-GhostDirectory.ps1`](scripts/New-GhostDirectory.ps1) reads [`ghost-users.csv`](scripts/ghost-users.csv) and:

- checks the CSV (required columns, known departments) before touching AD;
- creates OUs (protected from accidental deletion), groups, users and the admin account, **checking each one first**, so anything that exists is left alone;
- adds memberships, then sets managers in a second pass, once everyone exists;
- supports `-WhatIf`. The dry run showed 12 OUs, 4 groups, 10 users and 1 admin account, and changed nothing. [`script-dry-run.txt`](evidence/script-dry-run.txt)

## First run: the script said "created" and it wasn't true

Both initial passwords I entered failed the domain's complexity rule. At 9 characters they were above the 7-character minimum, but they were missing at least two of the four required character types. Every `New-ADUser` call failed with *"The password does not meet the length, complexity, or history requirement of the domain"*, yet the output said `created user` for every one.

Two things went wrong together:

1. **`New-ADUser` creates the account before it sets the password.** When the password is rejected, the account stays behind, disabled and with no password.
2. **My script didn't check.** The error didn't stop it, and the next line printed `created` regardless.

The result was 11 half-built accounts, all disabled, sitting in the right OUs and groups, behind a screen of green success messages. [`script-run-1-password-rejected.txt`](evidence/script-run-1-password-rejected.txt)

The fix:

- `-ErrorAction Stop` on account creation, so a rejected password stops the run instead of being skipped;
- a `catch` that deletes the half-built account and reports which user it stopped at;
- `created` printed only after a real success.

Now a bad password stops at the first user and leaves nothing behind. I deleted the 11 broken accounts and reran with proper passwords: the OUs and groups came back as `exists`, and every account was created cleanly. [`script-run-2.txt`](evidence/script-run-2.txt)

## Verification

All 11 accounts are enabled and set to change their password at first sign-in. [`accounts-and-rids.txt`](evidence/accounts-and-rids.txt)

An empty `PasswordLastSet` doesn't distinguish a missing password from a pending forced change, because both store a zero. The useful checks are `Enabled` and `pwdLastSet = 0`.

The RIDs, the last part of each account's SID, still record the failed run, because AD never reuses one:

| RIDs | Objects |
|---|---|
| 1101–1104 | the four groups |
| 1105–1115 | the 11 half-built accounts, now deleted and in the Recycle Bin |
| 1116–1126 | the real accounts |

RID 1100 was issued before this phase, and no object holds it, live or deleted. The likely cause is a creation attempt at the domain controller's first boot, when the RID allocator logged errors. That's probable, not proven.

A third run made no changes: no password prompts, and all 57 lines `exists`. That makes the script safe to rerun when someone is added to the CSV. [`script-run-3-rerun.txt`](evidence/script-run-3-rerun.txt)

| | Before | After |
|---|---|---|
| OUs (under Ghost) | 0 | 12 |
| Accounts (under Ghost) | 0 | 11 |
| Groups (domain) | 49 | 53 |
| Domain Admins | Administrator | Administrator, spatel.adm |

[`directory-after.txt`](evidence/directory-after.txt)
