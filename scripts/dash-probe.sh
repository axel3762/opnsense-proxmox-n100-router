#!/bin/sh
# dash-probe.sh - test the read-only API keys from the R7800 and show what each API returns.
# Run on the R7800 after creating /etc/dashboard/secrets.  Nothing is changed anywhere.
# Output: on screen and in /tmp/probe.txt (MAC addresses masked; check for your public IP before sharing).

SECRETS=/etc/dashboard/secrets
[ -r "$SECRETS" ] || { echo "Missing $SECRETS - create it first."; exit 1; }
. "$SECRETS"
command -v curl >/dev/null || { echo "curl is missing: run  apk add curl"; exit 1; }

OPN=https://10.0.20.1
PVE=https://10.0.20.2:8006
OUT=/tmp/probe.txt
: > "$OUT"

mask() { sed -E 's/([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}/xx:xx:xx:xx:xx:xx/g'; }

show() {  # name code body
  printf '\n=== %s  [HTTP %s]\n%s\n' "$1" "$2" "$(printf '%s' "$3" | head -c 700 | mask)" | tee -a "$OUT"
}

opn() {
  r=$(curl -sk -m 8 -u "$OPN_KEY:$OPN_SECRET" -w '\n%{http_code}' "$OPN$1")
  show "OPN $1" "$(printf '%s' "$r" | tail -n 1)" "$(printf '%s' "$r" | sed '$d')"
}
pve() {
  r=$(curl -sk -m 8 -H "Authorization: PVEAPIToken=$PVE_TOKEN" -w '\n%{http_code}' "$PVE$1")
  show "PVE $1" "$(printf '%s' "$r" | tail -n 1)" "$(printf '%s' "$r" | sed '$d')"
}

echo "OpenWrt: $(. /etc/openwrt_release; echo "$DISTRIB_DESCRIPTION")" | tee -a "$OUT"

for p in \
  /api/diagnostics/system/systemInformation \
  /api/diagnostics/system/systemResources \
  /api/diagnostics/system/systemTime \
  /api/diagnostics/system/systemTemperature \
  /api/diagnostics/activity/getActivity \
  /api/routes/gateway/status \
  /api/diagnostics/traffic/interface \
  /api/interfaces/overview/interfacesInfo \
  /api/dnsmasq/leases/search \
  /api/diagnostics/interface/getArp \
  /api/unbound/overview/totals/10 \
  /api/unbound/diagnostics/stats \
  /api/core/service/search
do opn "$p"; done

for p in \
  /api2/json/nodes/pve/status \
  /api2/json/nodes/pve/qemu \
  /api2/json/nodes/pve/lxc \
  /api2/json/nodes/pve/apt/update
do pve "$p"; done

echo
echo "Saved to $OUT"
echo "HTTP 200 = works, 401 = wrong key, 403 = key works but lacks a privilege, 404 = endpoint not in this version."
