#!/bin/bash
# Order matters: Front Door bills hourly, so remove it first.
# Resource group names as built: Project_1 (East US) and Project_1_B (West US 2).
set -e
az afd profile delete -g Project_1 --profile-name afd-p1 --yes
az network front-door waf-policy delete -g Project_1 -n wafp1 || true   # separate resource
az group delete -n Project_1_B --yes --no-wait
az group delete -n Project_1   --yes --no-wait
# Application Insights also created DefaultResourceGroup-WUS with a Log Analytics workspace.
# Delete it only if nothing else (for example another project) uses that workspace:
# az group delete -n DefaultResourceGroup-WUS --yes --no-wait
