#!/usr/bin/env bash
# Run once before building. Both are fixes for errors hit during the lab.

# 1. Resource Guard wizard showed "Error fetching Protected Operations" until this was registered.
az provider register --namespace Microsoft.DataProtection
az provider show --namespace Microsoft.DataProtection --query registrationState -o tsv

# 2. R5: allow only East US and West US on both resource groups.
#    Use the "Allowed locations" definition, NOT "Allowed locations for resource groups".
DEF=$(az policy definition list --query "[?displayName=='Allowed locations'].name | [0]" -o tsv)
for RG in Project_4 Project_4_DR; do
  az policy assignment create \
    --name "allowed-locations-$RG" \
    --display-name "Allowed locations" \
    --policy "$DEF" \
    --resource-group "$RG" \
    --params '{"listOfAllowedLocations":{"value":["eastus","westus"]}}'
done
