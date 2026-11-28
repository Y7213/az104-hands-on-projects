# Project 4: Clinic Ransomware-Ready Backup and Disaster Recovery

> One Windows VM and one file share for a small clinic. Daily backups, a second person's approval needed before anyone can delete them, a copy of the VM kept in a second region and tested, and an email when backup activity happens.


![Architecture exported from the Azure resource visualizer](images/00-architecture-resource-visualizer.jpg)


![Resource groups: Project_4 in East US and Project_4_DR in West US](images/01-resource-groups-east-and-west.png)

| | |
|---|---|
| **Level** | Intermediate |
| **Time** | About 2 days. Most of it is waiting: backups take 26 to 38 minutes, diagnostic logs take minutes to arrive, Site Recovery needs the first copy to finish |
| **Regions** | East US (workload and backup) and West US (disaster recovery) |
| **Cost** | Low to moderate. One small VM, a vault, a Log Analytics workspace, and Site Recovery replication all bill by the day. Tear down the same week |
| **AZ-104 areas** | Monitor and maintain: Azure Backup, Recovery Services vault, Azure Site Recovery, Azure Monitor alerts, Log Analytics. Governance: Azure Policy. Storage: Azure Files |

> [!WARNING]
> Site Recovery and the VM bill continuously. Follow [Teardown](#teardown) when you have finished.

---

## The scenario

A small clinic keeps patient files on an Azure file share and runs one Windows VM. Ransomware is the fear: an attacker (or one careless admin) who gets into the portal could delete the backups too. So no single administrator may be able to delete or weaken backups on their own, and the VM must be able to start in a second region if East US is lost. Only two approved regions may be used.

## Requirements and the evidence

| # | Requirement | Control used | Proven by |
|---|---|---|---|
| R1 | Daily backups with retention | Backup policies `pol-clinic-files` (Vault-Standard tier) and `pol-clinic-vm` (Standard) | Images 14 to 18, 35 |
| R2 | No single admin can delete backups | **Resource Guard** `guard-clinic-p4` with multi-user authorization (MUA) on the vault | Images 23 to 32. A second user with only Backup Contributor on the vault is refused when stopping backup (images 31, 32). After that user was given the **Backup MUA Operator** role on the guard, the same operation succeeded (no screenshot taken) |
| R3 | Files restorable from backup | Azure Files backup and restore from a recovery point | Images 20 to 22 (backup), image 11 (restore triggered) |
| R4 | Failover to a second region | Azure Site Recovery, East US to West US, with a test failover and cleanup | Images 55 to 68. Replication healthy, RPO about 35 seconds, test failover 2 minutes 37 seconds |
| R5 | Approved regions only | Azure Policy **Allowed locations** (East US, West US) on both resource groups | Images 3 to 5. Australia East is refused |
| R6 | Alerts on backup activity and failures | Action group `ag-clinic-p4`, activity log alert `alert-backup-activity`, built-in Backup Failure alert, diagnostic setting to Log Analytics | Images 37 to 54. Alert email received (image 47); failed and completed jobs queried in Log Analytics (images 50 to 52) |

## Architecture

Exported from the Azure resource visualizer for `Project_4` after the build.


The same design, including the West US side, as a simplified diagram:

```mermaid
flowchart LR
  subgraph East["East US: Project_4"]
    VM["vm-p4 (Windows Server 2025)<br/>10.10.0.4 in snet-vms"]
    FS["clinicbackup / clinic-files<br/>Azure Files share, 32 GiB"]
    RSV["Recovery Services vault<br/>rsv-clinic-p4 (LRS)"]
    RG["Resource Guard<br/>guard-clinic-p4"]
    LAW["Log Analytics<br/>law-clinic-p4"]
    AG["Action group<br/>ag-clinic-p4 (email)"]
  end
  subgraph West["West US: Project_4_DR and Site-recovery-vault-RG"]
    ASRV["Site Recovery vault<br/>Site-recovery-vault-westus"]
    REP["Replica disk + vnet-p4-asr"]
  end
  VM -- daily backup --> RSV
  FS -- daily backup --> RSV
  RG -. approval needed to delete .-> RSV
  RSV -- diagnostic setting diag-p4 --> LAW
  RSV -- activity log alert --> AG
  VM -- continuous replication --> REP
  ASRV -. control plane .-> REP
```

### Address plan

| Item | Range |
|---|---|
| `vnet-p4` | 10.10.0.0/16 |
| `snet-vms` | 10.10.0.0/24 (Azure reserves 5 addresses, so 251 are usable; default outbound access disabled) |
| `vnet-p4-asr` (created by Site Recovery in West US) | Mirrors the source network |

## Why each piece exists

| Piece | Why |
|---|---|
| Recovery Services vault `rsv-clinic-p4` | Holds backups for both the VM and the file share. Set to **locally redundant** (lab cost); soft delete is on and cannot be turned off |
| Backup policy | Defines schedule and retention. Daily retention must be **7 to 9999 days**, so a 2-day retention is rejected (image 16) |
| Standard vs Enhanced VM policy | The VM uses Trusted Launch, which pushed the wizard to **Enhanced**; the lab switched to a Standard policy (images 33, 35) |
| Vault-Standard vs Snapshot tier | Snapshot keeps the copy in the storage account; Vault-Standard copies it into the vault, which is what ransomware protection needs |
| Resource Guard | A separate resource that holds the approval. Protected operations (stop backup, delete data, change policy) need permission on the guard as well as on the vault |
| `Microsoft.DataProtection` provider | Must be registered or the Resource Guard wizard cannot list protected operations (images 23, 24) |
| Azure Policy Allowed locations | Enforces R5. Use **Allowed locations**, not "Allowed locations for resource groups", which only checks where groups live (images 3, 4) |
| Diagnostic setting `diag-p4` | Sends vault job, alert and health data to the workspace. Tables: `AddonAzureBackupJobs`, `AddonAzureBackupAlerts`, `AddonAzureBackupStorage`, `AddonAzureBackupProtectedInstance`, `AddonAzureBackupPolicy`, `CoreAzureBackup` |
| Activity log alert | Fires on each matching management event **after the rule exists** (delays of 7 to 20 minutes seen). It does not look back at earlier events |
| Action group | The part that actually sends the email. Alert rules only decide when to fire |
| Site Recovery | Replicates the VM and its disks to West US. Backup restores data; Site Recovery keeps a running copy. They solve different problems |

## Templates

[`template/`](template/) holds the three files exactly as the Azure portal exported them from `Project_4`. Apart from the file names, the only changes are three placeholders: the email address (`user@example.com`), the VM public IP (`203.0.113.10`) and the subscription ID (all zeros).

| File | Tool |
|---|---|
| `backup-and-disaster-recovery.json` | ARM template, Azure CLI / portal |
| `backup-and-disaster-recovery.bicep` | Azure CLI (Bicep) |
| `backup-and-disaster-recovery.tf` | Terraform |

**What the export contains:** the VM, NIC, public IP, NSG, `vnet-p4` and `snet-vms`, the storage account and file share, the vault with its five backup policies, the Resource Guard and the vault's link to it, the action group, the activity log alert, and the Log Analytics workspace.

**What it does not contain:** diagnostic settings, the actual backups (protected items), policy assignments, role assignments, and everything Site Recovery creates.

> [!NOTE]
> These are raw exports, **not** cleaned or test-deployed. About 700 of the roughly 760 resources are Log Analytics `tables` entries and a further 39 are `savedSearches`, which the workspace creates by default; they are noise. Exports also contain read-only values and no passwords. Treat them as a record of the final state, not a ready-to-run deployment.

### Rebuilding the disaster-recovery side

The template does not create the DR resources, because the portal made them during replication. To reproduce:

1. Deploy the template into `Project_4` (East US).
2. Create an **empty** resource group in West US: [`scripts/create-dr-rg.sh`](scripts/create-dr-rg.sh).
3. Enable backup on the VM and the file share, and attach the diagnostic setting.
4. On `vm-p4`, open **Disaster recovery**, choose West US as the target and `Project_4_DR` as the target group, and enable replication. The portal creates `Site-recovery-vault-RG` with the vault, a cache storage account and an Automation account on its own. That extra group is expected (image 69).

## Build order and why

1. **Register `Microsoft.DataProtection`** ([`scripts/prerequisites.sh`](scripts/prerequisites.sh)). Without it the guard wizard errors.
2. **Resource groups and the Allowed locations policy.** Done first so that every later resource is checked against R5.
3. **Network, storage account and file share.** The VM and share are the things being protected.
4. **Recovery Services vault and backup policies.** Policies must exist before anything can be attached to them.
5. **Resource Guard, then link it to the vault.** Done before real backups so that stop and delete are already guarded.
6. **Enable backup on the VM and the share.** Run "Backup now" once to create a first recovery point.
7. **Log Analytics workspace, then diagnostic setting.** The setting needs a destination.
8. **Action group, then alert rules.** An alert rule needs an action group to be useful.
9. **Create the empty `Project_4_DR` group, then enable Site Recovery.** Wait for the first recovery point.
10. **Test failover, then cleanup.** Test failover is non-disruptive; cleanup deletes the test VM.

## Prove it

| Check | How | Result |
|---|---|---|
| Wrong region is refused | Create a storage account in Australia East | Refused by policy (image 5) |
| A second admin cannot stop backups | As a user with only Backup Contributor on the vault, stop protection and retain data | Fails: no permission on the guard (images 31, 32) |
| The guard owner approves | Grant that user **Backup MUA Operator** on `guard-clinic-p4`, then repeat the operation | Succeeds (no screenshot taken) |
| Backup works | "Backup now" on the share, watch jobs | Snapshot completes, then transfer to vault (images 20 to 22) |
| Alerts email | Trigger a backup after the rule exists | Email from `alert-backup-activity` (image 47) |
| Failures reach the workspace | Overlap two backups of the same share | `UserErrorAnotherBackupToVaultInProgress` rows (images 49 to 52). Azure Files allows one job per share at a time |
| DR works | Test failover to `vnet-p4-asr` | `vm-p4-test` running in West US (images 64 to 66), cleaned up (image 67) |

## Screenshots

### Resource groups and the allowed-locations policy

1. [Resource groups: `Project_4` (East US) and the empty `Project_4_DR` (West US)](images/01-resource-groups-east-and-west.png)
2. [First policy assignment review: scope was the whole subscription, so it was redone at resource-group scope](images/02-policy-assignment-wrong-scope.png)
3. [Assignments list showing "Allowed locations for resource groups", the wrong definition (it only checks resource group locations)](images/03-policy-assignments-wrong-definition.png)
4. [Assignments list after the fix: "Allowed locations" on `Project_4` and `Project_4_DR`](images/04-policy-assignments-allowed-locations.png)
5. [R5: creating a storage account in Australia East is refused by the allowed-locations policy](images/05-policy-denies-australia-east.png)

### Network and storage

6. [`vnet-p4` overview (10.10.0.0/16)](images/06-vnet-p4-overview.png)
7. [The single subnet `snet-vms` (10.10.0.0/24)](images/07-subnet-snet-vms.png)
8. [New classic file share: the wizard defaults to 1024 GiB, which was lowered](images/08-file-share-default-1024gib.png)
9. [File share `clinic-files` reviewed at 32 GiB](images/09-file-share-review-32gib.png)
10. [Storage account `clinicbackup` before the share existed](images/10-storage-account-no-shares-yet.png)
11. [`clinic-files` with the test patient files uploaded](images/11-file-share-test-files.png)

### Vault and backup policies

12. [Recovery Services vault wizard: the default is Geo-redundant; this lab changed it to locally redundant](images/12-vault-redundancy-default-grs.png)
13. [Vault review: locally redundant, soft delete 14 days, immutability off, public network access](images/13-vault-review-lrs.png)
14. [Azure Files backup policy, Snapshot tier](images/14-policy-files-snapshot-tier.png)
15. [Azure Files backup policy, Vault-Standard tier (copy stored in the vault)](images/15-policy-files-vault-standard.png)
16. [Daily retention of 2 days rejected: the value must be between 7 and 9999](images/16-retention-minimum-seven-days.png)
17. [VM backup policy with the Standard type and the same retention error](images/17-policy-vm-standard.png)
18. [Policies in the vault: `pol-clinic-files`, `pol-clinic-vm` and the built-in ones](images/18-backup-policies-list.png)
19. [Azure Files backup item before the first backup finished ("initial backup pending")](images/19-backup-items-initial-pending.png)
20. [First backup jobs: configure backup, register, and the first backup in progress](images/20-backup-jobs-first-share-backup.png)
21. [Job details: "Take snapshot" completes first, then "Transfer data to vault"](images/21-backup-job-details-snapshot-then-transfer.png)
22. [`clinic-files` backup item: last backup success, recovery point type Snapshot and Vault-Standard](images/22-backup-item-recovery-point.png)

### Resource Guard (multi-user authorization)

23. [Resource Guard wizard: "Error fetching Protected Operations"](images/23-resource-guard-error-protected-operations.png)
24. [Resource providers: `Microsoft.DataProtection` had to be registered to fix that error](images/24-resource-provider-dataprotection.png)
25. [Creating `guard-clinic-p4`](images/25-resource-guard-basics.png)
26. [Protected operations chosen for the guard (restore is off by default)](images/26-resource-guard-protected-operations.png)
27. [Vault properties: soft delete always on, immutability off, multi-user authorization](images/27-vault-properties-security.png)
28. [`guard-clinic-p4` overview and the operations it protects](images/28-resource-guard-overview.png)
29. [Guard activity log is empty: a blocked attempt is not recorded here](images/29-resource-guard-activity-log-empty.png)
30. [Vault role assignments (the second user holds Backup Contributor on the vault)](images/30-vault-access-control.png)
31. [R2: the second user cannot stop protection and retain data without permission on the guard](images/31-accountant-stop-backup-denied.png)
32. [More blocked stop and delete attempts in the notifications pane](images/32-backup-items-blocked-notifications.png)

### VM backup

33. [VM wizard with backup on: Trusted Launch forced the Enhanced policy type](images/33-vm-wizard-backup-enhanced-policy.png)
34. [Vault backup items overview: one VM and one Azure Files item](images/34-vault-backup-items-overview.png)
35. [`vm-p4` backup item protected by `pol-clinic-vm` after switching to Standard](images/35-vm-backup-item-standard-policy.png)

### Alerts, action group and Log Analytics

36. [Wrong wizard: this "Create a workspace" is for Azure Virtual Desktop, not Log Analytics](images/36-wrong-workspace-wizard.png)
37. [Vault diagnostic setting `diag-p4` sending to `law-clinic-p4`](images/37-diagnostic-settings-diag-p4.png)
38. [Alert rules scoped to the vault](images/38-vault-alert-rules.png)
39. [Choosing the activity log signal for the alert rule](images/39-alert-select-signal.png)
40. [Rule condition: all Administrative operations on the vault](images/40-alert-condition-all-administrative.png)
41. [Rule details: `alert-backup-activity`](images/41-alert-details-name.png)
42. [Alert rule `alert-delete-backup-data`](images/42-alert-delete-backup-data-never-fired.png)
43. [Alert processing rule `apr-clinic-p4` (it only acts on alerts that have already fired)](images/43-alert-processing-rule.png)
44. [Built-in "Backup Failure" alert on the vault](images/44-vault-alerts-backup-failure.png)
45. [Action group `ag-clinic-p4`](images/45-action-group.png)
46. [Email confirming the address was added to the action group](images/46-email-added-to-action-group.png)
47. [R6: email from `alert-backup-activity` after a backup was triggered](images/47-email-alert-backup-activity.png)
48. [Vault activity log: the "Backup Protected Item" events behind the alert](images/48-vault-activity-log.png)
49. [Backup jobs: each 17-second failure starts inside a 26 to 38 minute job](images/49-backup-jobs-overlap-pattern.png)
50. [Workspace row for a failed job: `UserErrorAnotherBackupToVaultInProgress`](images/50-law-failed-job-row.png)
51. [Query `AddonAzureBackupJobs | where JobStatus == "Failed"`](images/51-law-failed-jobs-query.png)
52. [All four job rows in `AddonAzureBackupJobs`](images/52-law-jobs-four-rows.png)
53. [Every table the workspace received and its row count](images/53-law-table-counts.png)
54. [The `union withsource` query failing with "column already exists"](images/54-law-union-column-error.png)

### Site Recovery: replication and test failover

55. [`Project_4_DR` created empty in West US before replication](images/55-dr-resource-group-empty.png)
56. [Disaster recovery on `vm-p4`: target region West US](images/56-asr-basics-west-us.png)
57. [Advanced settings: target group `Project_4_DR`, new vault, policy, cache storage](images/57-asr-advanced-settings.png)
58. [First attempt: one deployment in `Site-recovery-vault-RG` failed](images/58-asr-deployment-failed.png)
59. [Replicated item right after the redeploy: healthy, 0% synchronized](images/59-asr-replicated-0-percent.png)
60. [Initial copy done: waiting for the first recovery point](images/60-asr-waiting-first-recovery-point.png)
61. [Protected, replication healthy, failover health "Warning"](images/61-asr-protected-failover-warning.png)
62. [Item overview: RPO 35 seconds, before the first test failover](images/62-asr-item-overview-rpo.png)
63. [Test failover: latest processed recovery point, `vnet-p4-asr`](images/63-asr-test-failover-settings.png)
64. [Site Recovery jobs: test failover succeeded in 2 minutes 37 seconds](images/64-asr-jobs-test-failover-succeeded.png)
65. [`Project_4_DR` during the test: VM, NIC, two disks, network, placement group](images/65-dr-group-after-test-failover.png)
66. [`vm-p4-test` running in West US, private IP only](images/66-dr-test-vm-running.png)
67. [After cleanup only the replica disk, network and placement group remain](images/67-dr-group-after-cleanup.png)
68. [Network settings: no compatible public IP exists in the target region](images/68-asr-network-public-ip-none.png)
69. [Resource groups at the end, including the auto-created `Site-recovery-vault-RG`](images/69-resource-groups-final.png)
70. [Everything left in `Project_4`](images/70-project-4-resource-list.png)

## Things that went wrong (and the fix)

| Problem | Cause | Fix |
|---|---|---|
| Resource Guard wizard: "Error fetching Protected Operations" | `Microsoft.DataProtection` provider not registered | Register it (images 23, 24) |
| Policy did not block the wrong region at first | The first assignment used "Allowed locations for resource groups" and a subscription scope | Reassign **Allowed locations** at resource-group scope (images 2 to 4) |
| Backup policy rejected | Daily retention of 2 days; minimum is 7 | Use 7 or more (images 16, 17) |
| VM only offered the Enhanced policy | Trusted Launch security type | Create a Standard policy and switch (images 33, 35) |
| Searching "Create a workspace" opened the wrong wizard | That wizard is for Azure Virtual Desktop | Create a **Log Analytics workspace** instead (image 36) |
| Second "Backup now" failed in about 17 seconds | Azure Files allows one backup job per share at a time | Wait for the running job to finish (image 49) |
| KQL `union withsource=...` errored | The column name already exists in these tables | Use `search * \| summarize count() by $table` (image 54) |
| First Site Recovery deployment failed | One of the deployments in `Site-recovery-vault-RG` failed | Redeploy; replication then started (image 58) |
| Failover Health showed a warning | No test failover had been run yet | It clears after a successful test failover (images 61, 62) |
| Test VM has no public IP | Public IPs are not carried across regions | Create a Standard static public IP in West US and set it in the item's Network blade, or use a recovery plan with an automation script (image 68) |

## Cost notes

| Item | Cost behaviour |
|---|---|
| VM `vm-p4` (Standard_D2s_v6) and its Premium disk | Bills while allocated |
| Site Recovery | Per protected instance per day, plus the replica disk and cache storage |
| Backup | Per protected instance plus storage used |
| Log Analytics | Per GB ingested; tiny here |
| Test failover VM | Billed until cleanup |

## Teardown

Order matters because backups, replication and the Resource Guard block deletion.

1. Delete the alert rules and action group.
2. **Disable replication** on `vm-p4` (Site Recovery).
3. In the vault, **stop backup and delete backup data** for the VM and the share (needs Owner and the guard's approval).
4. Remove multi-user authorization from the vault, then delete `guard-clinic-p4`.
5. Delete `Project_4`, `Project_4_DR`, `Site-recovery-vault-RG` and `AzureBackupRG_eastus_1`. Soft delete may keep the vault for 14 days; delete the data first.
6. Turn off elevated access if you used it, and check Cost Management the next day.

[`scripts/teardown.sh`](scripts/teardown.sh) covers the CLI parts.

## AZ-104 mapping

- **Monitor and maintain:** Recovery Services vault, backup policies, Azure Files backup, VM backup, Resource Guard, Azure Site Recovery, test failover and cleanup, Azure Monitor alerts, action groups, alert processing rules, diagnostic settings, Log Analytics and KQL
- **Governance:** Azure Policy Allowed locations, resource provider registration
- **Storage:** Azure Files shares, redundancy (LRS vault)
- **Networking:** VNet and subnet planning, Azure reserved addresses

> Unofficial study material. Not affiliated with or endorsed by Microsoft.
