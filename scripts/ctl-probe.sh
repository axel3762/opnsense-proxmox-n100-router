#!/bin/sh
# ctl-probe.sh - test the internet-control key from the R7800. Read-only: nothing is changed.
# Output: on screen and in /tmp/ctl-probe.txt (MAC addresses masked).
. /etc/dashboard/secrets
[ -n "$OPNCTL_KEY" ] && [ -n "$OPNCTL_SECRET" ] || { echo "OPNCTL_KEY / OPNCTL_SECRET missing in /etc/dashboard/secrets"; exit 1; }
OPN=https://10.0.20.1
OUT=/tmp/ctl-probe.txt
: > "$OUT"
mask() { sed -E 's/([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}/xx:xx:xx:xx:xx:xx/g'; }
get() {
  r=$(curl -sk -m 8 -u "$OPNCTL_KEY:$OPNCTL_SECRET" -w '\n%{http_code}' "$OPN$1")
  code=$(printf '%s' "$r" | tail -n 1); body=$(printf '%s' "$r" | sed '$d')
  printf '\n=== %s  [HTTP %s]\n%s\n' "$1" "$code" "$(printf '%s' "$body" | head -c 900 | mask)" | tee -a "$OUT"
}
for a in NetInfra NetAlways NetOff NetPause; do
  get "/api/firewall/alias/getAliasUUID/$a"
  uuid=$(printf '%s' "$body" | jsonfilter -e '@.uuid' 2>/dev/null)
  [ -n "$uuid" ] && get "/api/firewall/alias/getItem/$uuid"
done
get /api/firewall/alias_util/list/NetAlways
get /api/diagnostics/firewall/query_states
get /api/diagnostics/firewall/list_rule_ids
echo
echo "Saved to $OUT  (200 = works, 403 = missing privilege, 404 = not in this version)"
