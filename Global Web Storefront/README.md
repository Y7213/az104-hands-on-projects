# Project 1: Retailer Global Web Storefront

> A web storefront that keeps working when a server, a zone or a whole region fails. Microsoft's edge (Azure Front Door) takes every visit, blocks common attacks, and sends traffic to East US. If East US stops answering, it switches to a standby site in West US 2 by itself.

![Unified view of the whole project](images/00c-architecture-unified.png)

| | |
|---|---|
| **Level** | Intermediate to advanced |
| **Time** | About 1 day of work. Front Door changes take 10 to 15 minutes to apply, so there is a lot of waiting |
| **Regions** | East US (main site, resource group `Project_1`) and West US 2 (standby, resource group `Project_1_B`) |
| **Cost** | Moderate and continuous. Front Door Premium, Application Gateway, Bastion, a NAT gateway, five VMs and an App Service plan all bill by the hour. Tear down the same day |
| **AZ-104 areas** | Networking: virtual networks, NSGs, load balancing, Application Gateway, Front Door, NAT, Bastion. Compute: scale sets, VMs, App Service, deployment slots. Storage: blob lifecycle |

> [!WARNING]
> Everything here bills while it exists, and Front Door Premium is the largest item. Follow [Teardown](#teardown) when you finish.

---

## The scenario

An online retailer sells worldwide. Product images are served by one group of servers and the checkout by another, so a rush on images cannot starve checkout. Nobody should be able to reach a server directly from the internet. Attack traffic must be stopped at the edge. A new version of the site must go live with no downtime and be undoable quickly. If the whole main region is lost, customers should still see a working page within minutes.

## Requirements and the evidence

| # | Requirement | Control used | Status and proof |
|---|---|---|---|
| R1 | Survive a single backend failure | Two scale sets with 2 VMs each, spread over zones 1 and 2, behind Application Gateway. Autoscale min 2, max 4 | **Built**, not tested by stopping a VM. Images 17, 19, 21 to 24 |
| R2 | Release with no downtime, roll back fast | App Service **deployment slot** `staging` and a **swap** | **Proven.** Swap and swap-back done, images 26 to 33. The rollback time was not measured |
| R3 | `/images/*` and `/checkout/*` on separate pools | Application Gateway path-based rule, two backend pools | **Proven** through the gateway and through Front Door. Images 13, 21 to 24 |
| R4 | Block common attacks at the edge | Front Door Premium **WAF** policy `wafp1`, Prevention mode, Microsoft default rule set | **Proven.** First test returned 200 while the change was still applying, then 403. Images 44, 46, 47 |
| R5 | Fail over to region B within minutes | Front Door origin group with priority 1 (gateway) and priority 2 (App Service), health probe every 30 s | **Proven** by blocking Front Door at the gateway's NSG. Images 48 to 50 |
| R6 | Backends have no public IP | Private subnets, VMs without public IPs, Bastion for admin, NAT gateway for outbound only | **Proven.** Images 15 to 17 show the mistake and the fix |
| R7 | Email alerts (response time, unhealthy backend, CPU above 75%) | | **Not built in this lab.** Done in an earlier project. The only alert rule in `Project_1_B` was created automatically by Application Insights |
| R8 | Images to Cool tier after 20 days | Blob **lifecycle management** rule on `p1image9087567` | **Created but wrong.** The rule's prefix was `/images`, which matches no blob. It should be `images/`. See [Things that went wrong](#things-that-went-wrong-and-the-fix) |
| R9 | Budget alert at 80% | | **Not built in this lab.** Done in an earlier project |

## Architecture

Exported from the Azure resource visualizer, one picture for each resource group.

**Region A, `Project_1` (East US)**

![Resource visualizer for Project_1](images/00a-architecture-region-a-resource-visualizer.jpg)

**Region B, `Project_1_B` (West US 2)**

![Resource visualizer for Project_1_B](images/00b-architecture-region-b-resource-visualizer.jpg)

The same design as one picture, with the request path, the failover path and the settings that matter is the diagram at the top of this page ([`images/00c-architecture-unified.svg`](images/00c-architecture-unified.svg) is the editable version).

```mermaid
flowchart LR
  U[Customer] --> FD["Front Door Premium afd-p1<br/>WAF wafp1, route /*, probe every 30 s"]
  FD -- "priority 1" --> AGW["Application Gateway agw-p1<br/>East US"]
  FD -. "priority 2, only on failure" .-> APP["App Service app-p1-b-9989<br/>West US 2"]
  AGW -- "/images/*" --> IMG["vmss-p1-images<br/>2 VMs"]
  AGW -- "/checkout/* and /" --> CHK["vmss-p1-checkout<br/>2 VMs"]
  IMG -. "would call" .-> ILB["ilb-p1-api 10.0.3.10:8080"]
  CHK -. "would call" .-> ILB
  ILB --> API["vm-p1-api1 10.0.3.4"]
  BAS["Bastion"] -. "SSH" .-> IMG
  BAS -. "SSH" .-> CHK
  BAS -. "SSH" .-> API
```

### Address plan

| Subnet | Range | NSG | Contains |
|---|---|---|---|
| `snet-appGw` | 10.0.1.0/24 | `nsg-appGW` | Application Gateway `agw-p1` |
| `snet-web` | 10.0.2.0/24 | `nsg-web` | Both scale sets: images 10.0.2.4 and .5, checkout 10.0.2.6 and .7. NAT gateway attached |
| `snet-api` | 10.0.3.0/24 | `nsg-api` | API VM 10.0.3.4 and the internal load balancer 10.0.3.10. NAT gateway attached |
| `AzureBastionSubnet` | 10.0.4.0/26 | none | Bastion. The name is mandatory and the smallest allowed size is /26 |

The virtual network `vnet-p1` is 10.0.0.0/16. Azure reserves five addresses in every subnet (the first four and the last), which is why the first VM gets `.4`.

## Why each piece exists

| Piece | What it is | Why it is here |
|---|---|---|
| **Front Door Premium** `afd-p1` | Global layer 7 entry point at Microsoft's edge | One public address for customers, WAF, and health-based failover between regions. Premium is needed for the managed WAF rules |
| **WAF policy** `wafp1` + **security policy** `secpol-p1` | The rule set, and the link that applies it to the endpoint | A WAF policy does nothing until a security policy attaches it. Mode must be **Prevention** to block (Detection only logs) |
| **Origin group** `og-p1` | The servers Front Door chooses between | Priority 1 is the gateway, priority 2 is the App Service. Lowest number wins, so the standby is used only when the primary is unhealthy |
| **Application Gateway** `agw-p1` | Regional layer 7 load balancer | Splits `/images/*` and `/checkout/*` into separate pools. Standard_v2 with autoscale 1 to 2, no WAF of its own because Front Door does that |
| **Scale sets** (Flexible) | Two groups of nginx VMs, 2 each, zones 1 and 2 | Redundancy across zones; autoscale out above 70% CPU, in below 20% |
| **Internal load balancer** `ilb-p1-api` | Layer 4 balancer with only a private address | One stable address for the API tier. The web pages do not call it yet, so it demonstrates the pattern |
| **NSGs** | Subnet firewalls | `nsg-appGW` admits only Front Door (service tag `AzureFrontDoor.Backend`) and Gateway Manager. `nsg-web` admits only the gateway and Bastion. `nsg-api` admits only the web subnet and Bastion |
| **Bastion** `vnet-p1-Bastion` | Managed browser-based SSH | Lets an admin reach VMs that have no public IP or open SSH port |
| **NAT gateway** `nat-p1` | Outbound-only internet for private subnets | VMs need to install nginx but must not accept inbound connections |
| **App Service plan** `asp-p1-b` + app + `staging` slot | Standby site and release testing | Region B target for failover, and the swap demonstration. Slots need Standard tier or above; P0v4 was used |
| **Storage account** `p1image9087567` | Blob storage with an `images` container | Holds the lifecycle rule for R8. Nothing in the request path reads from it |

## Templates

[`template/`](template/) holds one ARM template exported from each resource group. Apart from the file names, the only changes are placeholders: the subscription ID (all zeros), the public IP of the author's home network (`203.0.113.10`, a documentation address) and the App Service custom domain verification ID.

| File | Exported from | Contents |
|---|---|---|
| `global-web-storefront-region-a-east-us.json` | `Project_1` | Front Door profile, endpoint, origin group and origins, route, security policy, WAF policy; Application Gateway; both scale sets and their autoscale settings; the five VMs, NICs and public IPs; ILB; NAT gateway; Bastion; vnet, subnets and NSGs; storage account and `images` container |
| `global-web-storefront-region-b-west-us-2.json` | `Project_1_B` | App Service plan, web app, `staging` slot, Application Insights and its automatic alert rule and action group |

> [!NOTE]
> These are raw exports of the final state, **not** cleaned or test-deployed. Treat them as a record, not a ready-to-run deployment.

**What the exports do not contain, and what to do about it**

- **Custom data (the nginx setup).** Exports drop it, so VMs deployed from the template would be blank. [`scripts/custom-data-*.sh`](scripts/) are *reconstructed* from the behaviour observed in testing, not the originals.
- **A VM admin password.** There is none in the template (the VMs allow password sign-in, user `azureuser`). Supply one at deployment.
- **The lifecycle rule.** There is no `managementPolicies` resource in the Region A export, which fits the rule having had the wrong prefix or not having been saved. Recreate it with prefix `images/`.
- **The web pages in Region B.** The "Region B production" and "NEW release" pages are files in the app, not in the template.
- **`deny-vnet-inbound` rules.** Not added in this lab (see [Not done](#not-done)).

**Things in the Region A export to change before redeploying**

- Public IP `ipAddress` values, the Bastion `dnsName`, and the Front Door origin host name `48.217.19.131` belong to the original deployment. The gateway gets a new IP, so update the origin.
- The scale sets are Flexible, so the export also lists their four instance VMs, NICs and disks as separate resources. Remove those and let the scale set create its own.
- Subnets appear twice (inline in the vnet and as separate resources). This is normal for exports.
- It includes the temporary rule `allow-myip-test` (priority 120). Delete it.

**Things in the Region B export**

- `WorkspaceResourceId` points at a Log Analytics workspace in `DefaultResourceGroup-WUS`, which is outside this group. Remove that line, or create the workspace first.
- `httpsOnly` is `false`, deliberately: Front Door's probe uses HTTP, and an HTTPS redirect would make the probe fail.

## Build order and why

1. **Virtual network, subnets, NSGs.** Everything else needs somewhere to live, and the NSGs must exist before the gateway so the gateway's required rule (Gateway Manager, ports 65200 to 65535) is in place.
2. **NAT gateway** on `snet-web` and `snet-api`, so VMs can reach the internet to install nginx without public IPs.
3. **Bastion**, so there is a way in to private VMs.
4. **API VM, then the internal load balancer.** The balancer's backend pool is the VM's NIC.
5. **Application Gateway** with two empty backend pools and a path-based rule. The pools are empty until the scale sets exist.
6. **Scale sets**, each pointed at its gateway pool at creation, with no public IP on the NIC.
7. **Region B:** plan, web app, `staging` slot; test the swap.
8. **Front Door:** custom create (not quick create) with two origins, a probe, the WAF and its security policy.
9. **Test, then failover drill, then teardown.**

## Prove it

[`scripts/tests.sh`](scripts/tests.sh) runs the checks. In short:

| Test | Expected |
|---|---|
| `/images/` a few times | `IMAGES pool …` with the instance name changing |
| `/checkout/` | `CHECKOUT pool …` |
| `/?q=%3Cscript%3Ealert(1)%3C/script%3E` | **403 Forbidden** (images 46 and 47) |
| Set `allow-frontdoor` to Deny, wait 2 to 3 minutes, open `/` | `Region B production` (images 49 and 50). `/checkout/` gives a 404 because the standby only has a root page (image 48) |
| Set the rule back to Allow | `/images/` works again after about 2 minutes |

## Screenshots

### Network and security

| Image | What it shows |
|---|---|
| ![](images/01-vnet-subnets-with-nsgs.png) | Subnets of `vnet-p1` with their NSGs attached (01) |
| ![](images/02-nsg-appgw-add-inbound-rule-gatewaymanager.png) | Adding the Gateway Manager rule on `nsg-appGW` (02) |
| ![](images/03-nsg-appgw-rules.png) | `nsg-appGW` rules: Gateway Manager, Front Door, and the temporary test rule (03) |
| ![](images/04-nsg-web-rules.png) | `nsg-web` rules (04) |
| ![](images/05-nsg-api-rules.png) | `nsg-api` rules (05) |

### API tier

| Image | What it shows |
|---|---|
| ![](images/06-bastion-terminal-vm-p1-api1.png) | Bastion session on `vm-p1-api1` (06) |
| ![](images/07-ilb-review.png) | Internal load balancer review page (07) |
| ![](images/08-ilb-overview.png) | Internal load balancer deployed (08) |

### Application Gateway

| Image | What it shows |
|---|---|
| ![](images/09-appgw-frontend-public-ip.png) | Frontend: public IP `pip-agw` (09) |
| ![](images/10-appgw-basics-autoscale.png) | Standard v2 with autoscale 1 to 2 (10) |
| ![](images/11-appgw-backend-pools.png) | Two backend pools (11) |
| ![](images/12-appgw-listener-lis-http.png) | HTTP listener on port 80 (12) |
| ![](images/13-appgw-routing-rule-backend-targets.png) | Path-based routing rule (13) |
| ![](images/14-appgw-review.png) | Review page (14) |

### Scale sets and the gateway in service

| Image | What it shows |
|---|---|
| ![](images/15-vmss-instances-with-public-ips-mistake.png) | The mistake: instances created with public IPs (15) |
| ![](images/16-vmss-nic-public-ip-disabled.png) | The fix: NIC public IP Disabled, NIC NSG None (16) |
| ![](images/17-vm-list-no-public-ips.png) | VM list showing no public IPs (17) |
| ![](images/18-appgw-backend-pools-two.png) | Pools with their targets (18) |
| ![](images/19-appgw-backend-health-4-of-4.png) | Backend health: 4 of 4 healthy (19) |
| ![](images/20-appgw-overview.png) | Gateway overview (20) |
| ![](images/21-images-pool-instance-1.png) ![](images/22-images-pool-instance-2.png) | `/images/` answered by two different instances (21, 22) |
| ![](images/23-checkout-pool-instance-1.png) ![](images/24-checkout-pool-instance-2.png) | `/checkout/` answered by two different instances (23, 24) |

### Region B and the slot swap

What was done: the production page and the staging page were different ("Region B production" and "Region B NEW release"). Swapping staging into production made the new release live with no downtime. Swapping again put the old version back, which is the rollback.

| Image | What it shows |
|---|---|
| ![](images/25-web-app-overview-west-us-2.png) | Web app deployed in West US 2 (25) |
| ![](images/26-deployment-slots.png) | Production and `staging` slots (26) |
| ![](images/27-production-page-before-swap.png) ![](images/28-staging-page-new-release.png) | Before: production shows "Region B production", staging shows "NEW release" (27, 28) |
| ![](images/29-swap-panel.png) | The swap panel and the configuration changes it lists (29) |
| ![](images/30-staging-url-after-first-swap.png) ![](images/32-production-url-after-first-swap.png) | After the first swap the two pages have traded places (30, 32) |
| ![](images/31-first-swap-notification.png) | First swap succeeded (31) |
| ![](images/33-second-swap-notification-rollback.png) | Second swap, the rollback (33) |
| ![](images/34-app-service-quota-error.png) | The quota error that moved Region B from West US to West US 2 (34) |

### Front Door

| Image | What it shows |
|---|---|
| ![](images/35-front-door-basics.png) | Basics: `afd-p1`, Premium (35) |
| ![](images/36-front-door-add-endpoint.png) | Endpoint `ep-p1` (36) |
| ![](images/37-origin-group-first-attempt-head-100s.png) | First origin group attempt: HEAD probe every 100 s, later corrected (37) |
| ![](images/38-security-policy-new-waf-policy.png) | Security policy `secpol-p1` creating WAF policy `wafp1` (38) |
| ![](images/39-route-settings.png) | Route: `/*`, HTTP and HTTPS accepted, forwarding HTTP only, caching off (39) |
| ![](images/40-origin-group-final-get-30s.png) | Final origin group: priorities 1 and 2, GET `/checkout/` every 30 s (40) |
| ![](images/41-front-door-review.png) | Final review page (41) |
| ![](images/42-endpoint-tab-route-and-security-policy.png) | Endpoint tab with the route and the security policy (42) |
| ![](images/43-front-door-overview.png) | Deployed profile (43) |
| ![](images/44-waf-policy-prevention-mode.png) | `wafp1`: Prevention mode, 1 association (44) |
| ![](images/45-app-service-https-only-off.png) | App Service with HTTPS only unticked (45) |

### Tests

| Image | What it shows |
|---|---|
| ![](images/46-waf-test-first-200.png) | WAF test while the change was still applying: 200 OK (46) |
| ![](images/47-waf-test-403-forbidden.png) | The same request a few minutes later: 403 Forbidden (47) |
| ![](images/48-failover-checkout-404-from-region-b.png) | Failover: `/checkout/` answered by Region B, which has no such page (48) |
| ![](images/49-failover-region-b-production-via-front-door.png) | Failover: the Front Door address shows "Region B production" (49) |
| ![](images/50-region-b-direct-url.png) | The App Service's own address shows the same page (50) |

## Things that went wrong (and the fix)

| Problem | Cause | Fix |
|---|---|---|
| App Service plan refused: quota 0 (image 34) | The subscription had no quota for the chosen SKUs in West US | Moved Region B to **West US 2**. Only the region changed, nothing else in the design |
| Gateway subnet rule rejected | The Gateway Manager rule was entered with port 8080 and any protocol | Gateway Manager, TCP, ports **65200 to 65535** |
| Bastion could not reach the API VM | `nsg-api` allowed 10.0.4.0/24, but the Bastion subnet is 10.0.4.0/26 | Source set to **10.0.4.0/26** |
| Internal load balancer showed backend unhealthy | The probe was TCP 80; nginx on the API VM listens on 8080 | Probe changed to **TCP 8080** |
| VMs had public IPs (images 15 to 17) | The scale set wizard created a public IP and a basic NSG for each NIC | Deleted and recreated both scale sets with NIC public IP **Disabled** and NIC NSG **None** |
| Direct test to the gateway timed out | `allow-myip-test` had the author's old home IP | Refreshed the rule with the current IP |
| Front Door review showed no WAF (image 41 shows the corrected version) | The first review page listed security policy and WAF policy as "None", and the probe was HEAD every 100 s | Added `secpol-p1` with `wafp1`; probe changed to GET every 30 s (images 37, 40) |
| WAF test returned 200 (image 46) | The Prevention change had not finished applying | Waited; the same request then returned 403 (image 47) |
| Standby would be marked unhealthy | App Service "HTTPS only" would answer the HTTP probe with a redirect | **HTTPS only = Off** (image 45) |
| Front Door only watched the images pool | The probe path was `/`, which the gateway sent to the images pool | Probe changed to `/checkout/`, and the gateway's default pool changed to checkout. See limitation below |
| Lifecycle rule would never match | Found while preparing this write-up: `prefixMatch` was `/images`. Prefixes have no leading slash | Use `images/`. The rule has not been re-checked since |

### A limitation worth knowing

Front Door can only probe one path per origin group. It sees the gateway as healthy if that one path answers, so it does not notice if only the *other* pool is down. A design that must fail over for either pool needs a second origin group and route (for example `/checkout/*` with its own probe), or a dedicated health path that checks every pool.

## Not done

- **Alerts (R7)** and **budget (R9)**: not part of this lab.
- **`deny-vnet-inbound` (priority 4000, source VirtualNetwork, Deny)** on `nsg-web` and `nsg-api`. Azure's default rule `AllowVnetInBound` (65000) lets any VNet subnet talk to any other, so without this deny rule the NSG allow rules do not by themselves isolate the subnets.
- **Tags** on resources. Tags do not inherit from the resource group.
- **Load and failure tests** (stopping VMs, Azure Load Testing).
- **A Traffic Manager comparison.** For reference: Traffic Manager answers DNS queries only, so DNS caching slows failover; Front Door proxies the traffic and switches as soon as probes fail.

## Cost notes

Everything bills by the hour while it exists (verify current prices on the Azure pricing pages): Front Door Premium (base fee plus usage), Application Gateway Standard v2, Bastion Basic, NAT gateway, five D2s_v6 VMs with Premium SSD disks, and the P0v4 App Service plan. Application Insights adds a Log Analytics workspace in `DefaultResourceGroup-WUS`.

## Teardown

Delete in this order so the expensive items go first. [`scripts/teardown.sh`](scripts/teardown.sh) covers it.

1. **Front Door** `afd-p1`, then the WAF policy `wafp1` (a separate resource).
2. **`Project_1_B`** (the App Service plan is what bills).
3. **`Project_1`** (gateway, Bastion, NAT, scale sets, VMs, storage).
4. **`DefaultResourceGroup-WUS`** only if nothing else uses its Log Analytics workspace.
5. Check Cost Management the next day.

## AZ-104 mapping

- **Networking:** virtual networks and subnets, Azure reserved addresses, NSG rules and priorities, service tags, NAT gateway, Bastion, internal and public load balancing, Application Gateway path routing, Front Door, WAF, health probes
- **Compute:** scale sets (Flexible orchestration, zones, autoscale), VMs without public IPs, custom data, App Service plans and tiers, deployment slots and swap, HTTPS only setting
- **Storage:** blob containers, lifecycle management and its prefix rules
- **Monitor and maintain:** Application Insights, health probes, backend health

> Unofficial study material. Not affiliated with or endorsed by Microsoft.
