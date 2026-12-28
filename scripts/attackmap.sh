#!/bin/sh
# attackmap.sh - runs every minute from cron on the R7800.
# Reads OPNsense's firewall log (read-only key, "Diagnostics: Firewall Log: Live View"),
# counts blocked attempts from the internet (WAN, inbound, IPv4) exactly once each (by __digest__),
# looks up the source country locally (DB-IP Lite, CC BY 4.0, kept in RAM, refreshed monthly)
# and writes /tmp/attack/summary.json for the status page.
. /usr/share/libubox/jshn.sh
. /etc/dashboard/secrets
A=/tmp/attack
WANIF=vtnet1
HIST=/root/attackmap-days.txt     # "YYYY-MM-DD total" per day, persisted at most hourly
mkdir -p "$A"
[ -f "$A/lock" ] && kill -0 "$(cat "$A/lock")" 2>/dev/null && exit 0
echo $$ > "$A/lock"
trap 'rm -f "$A/lock"' EXIT
age() { [ -f "$1" ] && echo $(( $(date +%s) - $(date -r "$1" +%s) )) || echo 999999; }

# ---------------------------------------------------------------- country database (background)
geo_update() {
  for m in "$(date +%Y-%m)" "$(date -d "@$(( $(date +%s) - 20 * 86400 ))" +%Y-%m)"; do
    if curl -sfL -m 180 "https://download.db-ip.com/free/dbip-country-lite-$m.csv.gz" -o "$A/geo.gz"; then
      gunzip -c "$A/geo.gz" | tr -d '"' | awk -F, '$1 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ {
          split($1, a, "."); split($2, b, ".")
          printf "%.0f %.0f %s\n", a[1]*16777216 + a[2]*65536 + a[3]*256 + a[4], b[1]*16777216 + b[2]*65536 + b[3]*256 + b[4], $3 }' > "$A/geo4.tmp"
      rm -f "$A/geo.gz"
      if [ -s "$A/geo4.tmp" ]; then mv "$A/geo4.tmp" "$A/geo4"; echo "$m" > "$A/geo.month"; logger -t attackmap "country database $m loaded"; return 0; fi
    fi
  done
  logger -t attackmap "country database download failed"; return 1
}
if [ ! -s "$A/geo4" ] || [ "$(age "$A/geo4")" -gt 2764800 ]; then
  if [ "$(age "$A/geo.try")" -gt 3600 ]; then touch "$A/geo.try"; ( geo_update ) </dev/null >/dev/null 2>&1 & fi
fi

# ---------------------------------------------------------------- new blocked attempts
LOGJ=$(curl -sk -m 20 -u "$OPN_KEY:$OPN_SECRET" "https://10.0.20.1/api/diagnostics/firewall/log?limit=1000")
case "$LOGJ" in \[*) ok=1 ;; *) ok=0 ;; esac
touch "$A/seen"
if [ $ok = 1 ]; then
  echo "$LOGJ" | awk '{ gsub(/\},\{/, "}\n{"); print }' | awk -v wan="$WANIF" -v seenf="$A/seen" '
    function f(k,   r) { if (match($0, "\"" k "\":\"[^\"]*\"")) { r = substr($0, RSTART, RLENGTH); sub(/^"[^"]*":"/, "", r); sub(/"$/, "", r); return r } return "" }
    BEGIN { while ((getline l < seenf) > 0) seen[l] = 1 }
    {
      if (f("action") != "block" || f("dir") != "in" || f("interface") != wan || f("ipversion") != "4") next
      d = f("__digest__"); if (d == "" || (d in seen)) next
      seen[d] = 1
      ts = f("__timestamp__"); p = f("dstport"); if (p == "") p = "-"
      print d, substr(ts, 1, 10), substr(ts, 12, 5), f("src"), p, f("protoname")
    }' > "$A/new"
  if [ -s "$A/new" ]; then
    awk '{print $1}' "$A/new" >> "$A/seen"
    tail -n 6000 "$A/seen" > "$A/seen.tmp" && mv "$A/seen.tmp" "$A/seen"
    awk '{ print $3, $4, $5, $6 > ("'"$A"'/day-" $2) }' "$A/new"
  fi
  # keep 2 days of raw lines in RAM
  for f in "$A"/day-*; do [ -f "$f" ] || continue; [ "$(age "$f")" -gt 172800 ] && rm -f "$f"; done
fi

TODAY=$(date +%F)
DAY=$A/day-$TODAY
touch "$DAY"

# ---------------------------------------------------------------- country lookup for new addresses
touch "$A/ipcc"
if [ -s "$A/geo4" ]; then
  awk 'NR == FNR { known[$1] = 1; next } !($2 in known) { print $2 }' "$A/ipcc" "$DAY" | sort -u |
    awk -F. '{ printf "%.0f %s\n", $1*16777216 + $2*65536 + $3*256 + $4, $0 }' | sort -n > "$A/q"
  if [ -s "$A/q" ]; then
    awk 'NR == FNR { qi[++n] = $1; qip[n] = $2; next }
         FNR == 1 { i = 1 }
         { while (i <= n && qi[i] < $1) { print qip[i], "--"; i++ }
           while (i <= n && qi[i] <= $2) { print qip[i], $3; i++ }
           if (i > n) exit }
         END { while (i <= n) { print qip[i], "--"; i++ } }' "$A/q" "$A/geo4" >> "$A/ipcc"
    tail -n 20000 "$A/ipcc" > "$A/ipcc.tmp" && mv "$A/ipcc.tmp" "$A/ipcc"
  fi
fi

# ---------------------------------------------------------------- summary
total=$(wc -l < "$DAY" | tr -d ' ')
touch "$HIST"; [ -f "$A/days" ] || cp "$HIST" "$A/days" 2>/dev/null; touch "$A/days"
{ grep -v "^$TODAY " "$A/days"; echo "$TODAY $total"; } | sort | tail -n 30 > "$A/days.tmp" && mv "$A/days.tmp" "$A/days"
[ "$(age "$HIST")" -gt 3600 ] && cp "$A/days" "$HIST"

json_init
json_add_boolean ok "$ok"
json_add_string date "$TODAY"
json_add_int total "$total"
json_add_int ips "$(awk '{print $2}' "$DAY" | sort -u | wc -l | tr -d ' ')"
json_add_string db "$(cat "$A/geo.month" 2>/dev/null)"
json_add_int updated "$(date +%s)"
json_add_array countries
awk 'NR == FNR { cc[$1] = $2; next } { c = ($2 in cc) ? cc[$2] : "--"; n[c]++ } END { for (c in n) print n[c], c }' "$A/ipcc" "$DAY" |
  sort -rn | head -n 40 > "$A/c.tmp"
while read -r n c; do json_add_object; json_add_string cc "$c"; json_add_int n "$n"; json_close_object; done < "$A/c.tmp"
json_close_array
json_add_array ports
awk '{ k = $3 "/" tolower($4); n[k]++ } END { for (k in n) print n[k], k }' "$DAY" | sort -rn | head -n 10 > "$A/p.tmp"
while read -r n k; do json_add_object; json_add_string port "${k%%/*}"; json_add_string proto "${k#*/}"; json_add_int n "$n"; json_close_object; done < "$A/p.tmp"
json_close_array
json_add_array hours
awk '{ h = substr($1, 1, 2) + 0; n[h]++ } END { for (h = 0; h < 24; h++) print n[h] + 0 }' "$DAY" > "$A/h.tmp"
while read -r n; do json_add_int "" "$n"; done < "$A/h.tmp"
json_close_array
json_add_array recent
tail -n 12 "$DAY" | awk 'NR == FNR { cc[$1] = $2; next } { print $1, $2, $3, $4, (($2 in cc) ? cc[$2] : "--") }' "$A/ipcc" - > "$A/r.tmp"
while read -r t ip p pr c; do json_add_object; json_add_string t "$t"; json_add_string ip "$ip"; json_add_string port "$p"; json_add_string proto "$pr"; json_add_string cc "$c"; json_close_object; done < "$A/r.tmp"
json_close_array
json_add_array days
tail -n 7 "$A/days" > "$A/d.tmp"
while read -r d n; do json_add_object; json_add_string d "$d"; json_add_int n "$n"; json_close_object; done < "$A/d.tmp"
json_close_array
json_dump > "$A/summary.tmp" && mv "$A/summary.tmp" "$A/summary.json"
rm -f "$A/c.tmp" "$A/p.tmp" "$A/h.tmp" "$A/r.tmp" "$A/d.tmp" "$A/q" "$A/new"
