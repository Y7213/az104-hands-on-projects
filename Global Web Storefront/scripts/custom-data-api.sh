#!/bin/bash
# RECONSTRUCTED, not the original (see custom-data-images.sh). nginx listening on 8080 only,
# which is what the internal load balancer probes (TCP 8080) and what "curl localhost:8080" tested.
# The exact text the original page returned is not recorded.
apt-get update -y
apt-get install -y nginx
sed -i 's/listen 80 default_server;/listen 8080 default_server;/; s/listen \[::\]:80 default_server;/listen [::]:8080 default_server;/' /etc/nginx/sites-available/default
echo "API $(hostname)" > /var/www/html/index.html
systemctl restart nginx
