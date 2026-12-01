#!/bin/bash
# Usage: ./tests.sh <your-endpoint>.z03.azurefd.net
# Wait 10 to 15 minutes after any Front Door change before testing.
EP="${1:?usage: tests.sh <endpoint hostname>}"
echo "--- /images/ and /checkout/ (run each a few times; the instance name should vary)"
curl -s "http://$EP/images/";   curl -s "http://$EP/images/"
curl -s "http://$EP/checkout/"; curl -s "http://$EP/checkout/"
echo "--- WAF: a fake cross-site scripting request. Expect HTTP/1.1 403 Forbidden"
curl -i "http://$EP/?q=%3Cscript%3Ealert(1)%3C/script%3E" | head -1
echo "--- Failover drill (portal): nsg-appGW > allow-frontdoor > Action = Deny, wait 2-3 min,"
echo "    then open http://$EP/  and expect: Region B production. Set the rule back to Allow."
