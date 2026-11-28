#!/usr/bin/env bash
# Order matters: replication and backups hold locks on the vaults, and the Resource Guard
# blocks stop/delete until it is removed. Run as Owner with elevated access if needed.
# Several steps are portal-only; this script covers the CLI parts. See README > Teardown.
set -euo pipefail

# 1. Alert rules and action group (stop emails and cost)
az monitor activity-log alert delete -g Project_4 -n alert-backup-activity || true
az monitor activity-log alert delete -g Project_4 -n alert-delete-backup-data || true
az monitor action-group delete       -g Project_4 -n ag-clinic-p4 || true

# 2. Portal first: Disable replication on vm-p4 (Site Recovery), then
#    vault rsv-clinic-p4 > Backup items > Stop backup > Delete backup data (VM and file share),
#    then vault > Properties > Multi-user authorization > remove the Resource Guard.

# 3. Resource Guard, then the groups
az dataprotection resource-guard delete -g Project_4 -n guard-clinic-p4 || true
az group delete -n Project_4_DR            --yes --no-wait
az group delete -n Site-recovery-vault-RG  --yes --no-wait
az group delete -n Project_4               --yes --no-wait
# Backup also creates AzureBackupRG_eastus_1 for instant-restore snapshots; delete it last
# (it empties once the VM's recovery points are gone).
az group delete -n AzureBackupRG_eastus_1  --yes --no-wait || true
