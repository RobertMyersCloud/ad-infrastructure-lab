# 05: Backup and restore

Three deletions, each restored and checked against a reading taken before the delete. The question each time wasn't "did it come back?" but "did the *same* object come back, with its links?" Both VMs had a `phase04-done` snapshot as the rollback point. None was needed.

| | Deleted | Restored with | Came back identical? |
|---|---|---|---|
| 1 | A user | AD Recycle Bin, by GUID | Yes: same RID and GUID, groups and manager |
| 2 | An OU and the two users in it | Recycle Bin, parent first, then children by GUID | Yes, once deletion protection was turned back on |
| 3 | A GPO | `Backup-GPO` / `Restore-GPO`, then relinked | Yes: same GPO ID, settings and permissions. The link had to be put back by hand. |

## Before starting

The Recycle Bin, enabled in phase 02 before any objects existed, was still on. [`01`](evidence/01-recycle-bin-check.txt)

It already held 11 deleted users: the half-built accounts from phase 02's failed script run, RIDs 1105–1115. Each has the same name as a live account, so none of them could ever be restored. They became the trap in both user restores. [`02`](evidence/02-recycle-bin-contents.txt)

## Restore 1: a deleted user

Riley Ford (rford) recorded, deleted, restored, then read back. [`03`](evidence/03-user-before.txt) → [`04`](evidence/04-user-delete.txt) → [`05`](evidence/05-user-deleted-state.txt) → [`06`](evidence/06-user-restore.txt) → [`07`](evidence/07-user-after.txt)

**The trap:** after the delete, the Recycle Bin held **two deleted rfords**: RID 1115 from phase 02 and RID 1126, the real one. A restore by name is ambiguous. Restoring by the GUID recorded beforehand brought back the right one.

**Result:** a diff of the before and after readings shows all 10 fields identical: the same RID and GUID, OU, title, manager, and both group memberships. That's the difference from recreating an account: a new rford would get a new SID and lose every group and permission granted to the old one.

## Restore 2: a deleted OU

The IT OU holds Sam Patel and Riley Ford. [`08`](evidence/08-ou-before.txt)

**The protection works.** A recursive delete by a Domain Admin was refused with "Access is denied", which is ProtectedFromAccidentalDeletion, not a missing permission. A readback confirmed the failed command hadn't removed the users inside before failing on the OU. [`09`](evidence/09-ou-protection.txt)

**Protection off, then the delete.** That's the realistic path: someone turns protection off to move or tidy something, then deletes the wrong OU. [`10`](evidence/10-ou-delete.txt)

**What the Recycle Bin held:** [`11`](evidence/11-ou-deleted-state.txt)
- the OU, whose former parent still existed, so it could be restored;
- **four** users whose last home was the deleted OU: the two real accounts and the two phase 02 husks with the same names.

**The restore order:** the OU first, because a child can't go back into a parent that's still deleted. Then exactly the two real users, by the GUIDs recorded before the delete. A filter like "everything that was in the IT OU" would have caught the husks too. [`12`](evidence/12-ou-restore.txt)

**Result:** [`13`](evidence/13-ou-after.txt)
- The same three GUIDs and RIDs as before.
- Every link came back: both group memberships, Riley's manager (Sam), Sam's direct report (Riley), and Sam's own manager.
- **The OU came back unprotected,** the state it was deleted in. Turning protection back on was part of the fix. After that, a diff against the "before" table was identical.

## Restore 3: a deleted GPO

The Recycle Bin can't do this alone, because a GPO lives in three places:

| Part | Where | Survives a delete? |
|---|---|---|
| GPO object | AD | Yes, in the Recycle Bin |
| Settings | SYSVOL files | No |
| Link to the OU | An attribute on the **OU** | No |

**Backup first.** `Backup-GPO -All` captured all four GPOs. The backup was kept on the DC for this test; in production it belongs on another server and off-site. [`14`](evidence/14-gpo-backup.txt)

**WS-Baseline's link recorded** (order 1, ahead of WS-LAPS), then the GPO deleted. `Remove-GPO` asked for no confirmation, unlike the user and OU deletes. [`15`](evidence/15-gpo-before.txt), [`16`](evidence/16-gpo-delete.txt)

**After the delete,** the link and the SYSVOL folder were gone, and only the AD object was in the Recycle Bin. Undeleting that alone would give a GPO with no settings and no link.

**`Restore-GPO` from the backup** recreated it with its **original GPO ID** and version, with all four settings and the original permissions. `Import-GPO` would have created a new ID and left the permissions behind. The creation time was new: the GPO was rebuilt from the backup, not undeleted. [`17`](evidence/17-gpo-restore.txt)

**The trap:** the link didn't come back. The GPO looked complete and applied to nothing. Its description still said "Linked to Ghost Workstations OU", which was now untrue. Relinking with `-Order 1` put it back exactly as recorded. Both the links and the permissions diffed identical to their baselines. [`18`](evidence/18-gpo-relink.txt)

**Proof on WS01:** gpresult shows WS-Baseline applied first again, and the registry shows the screen lock, hide-last-user and banner values back. [`19`](evidence/19-gpo-verified.txt)

## What a restore runbook needs from this

- **Record GUIDs before you need them.** Names repeat in the Recycle Bin; GUIDs don't.
- **Parents before children.**
- **Turn deletion protection back on.** A restored OU comes back the way it was deleted.
- **Back up GPOs on a schedule.** The Recycle Bin doesn't cover them.
- **Relink after a GPO restore, in the original order.** The backup doesn't hold links.
- **Check the workstation, not just the DC.**

## Snapshots

Both VMs have a new `phase05-done` snapshot. It's also the only copy of `C:\GPOBackups` outside DC01. The thin pool barely moved, from 20.21% to 20.23% used, with metadata at 1.24%. [`phase05-snapshots.txt`](evidence/phase05-snapshots.txt)
