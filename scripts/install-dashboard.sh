#!/bin/sh
# install-dashboard.sh - install the home dashboard on the R7800 (OpenWrt 25.12).
# Run from the unpacked folder:  sh scripts/install-dashboard.sh
# Safe to run again (updates the files, keeps names, reminders and keys).
cd "$(dirname "$0")/.." || exit 1
say() { echo; echo "=== $1"; }

say "Checks"
[ -r /etc/dashboard/secrets ] || { echo "Missing /etc/dashboard/secrets (the API keys). Create it first."; exit 1; }
chmod 600 /etc/dashboard/secrets
if ! command -v curl >/dev/null; then
  apk add curl >/dev/null 2>&1 && echo "  installed curl" || { echo "  could not install curl - is the R7800 online?"; exit 1; }
fi
echo "  ok"

say "Files"
cp www/home.html /www/home.html
cp www/cgi-bin/home-status /www/cgi-bin/home-status
cp scripts/remind.sh scripts/netcheck.sh scripts/inetctl.sh scripts/push.sh scripts/tripwire.sh scripts/attackmap.sh /root/
cp www/home-map.svg /www/home-map.svg && chmod 644 /www/home-map.svg
chmod 644 /www/home.html
chmod 755 /www/cgi-bin/home-status /scripts/remind.sh /scripts/netcheck.sh /scripts/inetctl.sh /scripts/push.sh /scripts/tripwire.sh /scripts/attackmap.sh
mkdir -p /etc/dashboard/heatmap
[ -f /etc/dashboard/names ] || : > /etc/dashboard/names
chmod 600 /etc/dashboard/names
touch /root/reminders.txt /root/outages.txt
if [ ! -s /root/remind-topic ]; then
  echo "home-$(tr -dc 'a-z0-9' < /dev/urandom | head -c 20)" > /root/remind-topic
  echo "  new private ntfy topic created"
fi
rm -rf /tmp/home-cache
echo "  ok"

say "Tripwire (decoy 10.0.40.9 on the IoT network)"
mkdir -p /etc/nftables.d
cp scripts/50-tripwire.nft /etc/nftables.d/50-tripwire.nft
touch /root/tripwire.txt
if [ "$(uci -q get network.iot.ipaddr)" != "10.0.40.9" ]; then
  uci set network.iot.proto='static'
  uci set network.iot.ipaddr='10.0.40.9'
  uci set network.iot.netmask='255.255.255.0'
  uci -q delete network.iot.gateway
  uci commit network
  echo "  decoy address added - the IoT Wi-Fi blinks off for a few seconds"
  service network reload
  sleep 8
fi
service firewall reload >/dev/null 2>&1
if nft list chain inet fw4 tripwire_input >/dev/null 2>&1; then echo "  armed"; else echo "  NOT armed - see docs/status-page.md, Troubleshooting"; fi

say "Scheduled jobs"
touch /etc/crontabs/root
grep -qF "/scripts/netcheck.sh" /etc/crontabs/root || echo "* * * * * /scripts/netcheck.sh" >> /etc/crontabs/root
grep -qF "/scripts/tripwire.sh" /etc/crontabs/root || echo "* * * * * /scripts/tripwire.sh" >> /etc/crontabs/root
grep -qF "/scripts/attackmap.sh" /etc/crontabs/root || echo "* * * * * /scripts/attackmap.sh" >> /etc/crontabs/root
if grep -q '^OPNCTL_KEY=' /etc/dashboard/secrets; then
  grep -qF "/scripts/inetctl.sh" /etc/crontabs/root || echo "* * * * * /scripts/inetctl.sh apply" >> /etc/crontabs/root
fi
/scripts/remind.sh --apply
service cron enable
service cron restart
echo "  ok"

say "Keep everything when flashing new firmware"
for f in /etc/dashboard/ /www/home.html /www/cgi-bin/home-status /scripts/remind.sh /scripts/netcheck.sh /scripts/inetctl.sh \
         /scripts/push.sh /scripts/tripwire.sh /root/tripwire.txt /etc/nftables.d/50-tripwire.nft \
         /scripts/attackmap.sh /root/attackmap-days.txt /www/home-map.svg \
         /root/reminders.txt /root/remind-topic /root/outages.txt /etc/crontabs/root; do
  grep -qxF "$f" /etc/sysupgrade.conf || echo "$f" >> /etc/sysupgrade.conf
done
echo "  ok"

say "Test"
/scripts/netcheck.sh
out=$(QUERY_STRING="" REQUEST_METHOD=GET /www/cgi-bin/home-status | sed '1,3d')
if echo "$out" | jsonfilter -e '@.r7800.host' >/dev/null 2>&1; then
  echo "  data endpoint works"
  echo "  OPNsense reachable: $(echo "$out" | jsonfilter -e '@.opn.ok')   Proxmox reachable: $(echo "$out" | jsonfilter -e '@.pve.ok')"
else
  echo "  data endpoint returned something unexpected:"
  echo "$out" | head -c 600; echo
fi
dev=$(QUERY_STRING="section=devices" REQUEST_METHOD=GET /www/cgi-bin/home-status | sed '1,3d')
echo "  device list from OPNsense ARP table: $(echo "$dev" | jsonfilter -e '@.arp_ok' 2>/dev/null) (true = works)"
. /etc/dashboard/secrets
echo "  ARP sample (useful if the device list stays empty):"
curl -sk -m 6 -u "$OPN_KEY:$OPN_SECRET" https://10.0.20.1/api/diagnostics/interface/get_arp | head -c 300 | sed -E 's/([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}/xx:xx:xx:xx:xx:xx/g'; echo

say "Internet control"
if grep -q '^OPNCTL_KEY=' /etc/dashboard/secrets; then
  /scripts/inetctl.sh selftest
else
  echo "  skipped: no OPNCTL_KEY in /etc/dashboard/secrets yet"
fi

say "Attack map"
/scripts/attackmap.sh
if [ -s /tmp/attack/summary.json ]; then
  echo "  blocked today so far: $(jsonfilter -i /tmp/attack/summary.json -e '@.total')   firewall log readable: $(jsonfilter -i /tmp/attack/summary.json -e '@.ok')"
  echo "  the country database (about 5 MB) downloads in the background - countries appear within a few minutes"
else
  echo "  no summary yet - see docs/status-page.md, Troubleshooting"
fi
echo
echo "Done. Open https://10.0.20.3/home.html"
