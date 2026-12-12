# 00: Lab layout

The domain runs on **yoda**, a Proxmox VE host on my lab LAN (10.10.20.0/24, behind a TP-Link ER605 at 10.10.20.1). I drive it over SSH.

## What was on the host

| VMID | Name | Role |
|---|---|---|
| 110 | DC01 | Domain controller (Windows Server 2025) |
| 111 | WS01 | Domain workstation (Windows 11) |
| 120 | splunk | SIEM, already running |
| 130 | target01 | Scan target for other labs, already running |

All four together use 24 GB of yoda's 32 GB of RAM. [`vm-inventory.txt`](evidence/vm-inventory.txt)

## Storage

Every snapshot printed a warning that the thin-provisioned volumes add up to more than the storage pool can hold. That warning only matters if real usage gets close to full, because a full thin pool can corrupt every VM on it at once. I checked actual usage before building anything:

| Pool | Size | Data used | Metadata used |
|---|---|---|---|
| pve/data | 793.8 GiB | 13.12% | 0.79% |

About 690 GiB free, so the overcommit is safe at this size. [`storage-pool.txt`](evidence/storage-pool.txt)

## Starting the build from a known point

DC01 had been built earlier. I wanted the whole domain controller build on record, so I reset it to the snapshot taken just after the rename and static IP, before Active Directory was installed. I took a snapshot of its existing state first, so the reset could be undone.

1. Took a snapshot of DC01's current state, and confirmed it appeared in the snapshot tree. [`dc01-safety-snapshot.txt`](evidence/dc01-safety-snapshot.txt)
2. Rolled DC01 back to `pre-adds`. On LVM-thin, a rollback deletes the live disk and recreates it from the snapshot; the snapshots themselves are untouched.
3. Confirmed `current` now sits under `pre-adds`, and the safety snapshot is still there. [`dc01-rollback.txt`](evidence/dc01-rollback.txt)

WS01 only had a snapshot from after it was set up, so it gets reinstalled when it joins the domain, rather than rejoining with leftovers from the old domain.
