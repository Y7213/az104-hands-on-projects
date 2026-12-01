#!/bin/bash
# RECONSTRUCTED, not the original. The portal export does not include custom data, and the
# original script was not saved. This reproduces the behaviour seen in testing: nginx on port 80
# answering "IMAGES pool <hostname>" at / and at /images/. Replace with your own if you kept it.
apt-get update -y
apt-get install -y nginx
mkdir -p /var/www/html/images
echo "IMAGES pool $(hostname)" | tee /var/www/html/index.html /var/www/html/images/index.html
systemctl enable --now nginx
