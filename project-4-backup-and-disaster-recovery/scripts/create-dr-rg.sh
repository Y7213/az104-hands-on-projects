#!/usr/bin/env bash
# Create the EMPTY disaster-recovery resource group the lab used as the failover target.
# Everything else in the DR region is created by the portal when replication is enabled.
set -euo pipefail
az group create -n Project_4_DR -l westus
