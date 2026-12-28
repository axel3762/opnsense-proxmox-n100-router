#!/bin/sh
# tripwire.sh - runs every minute from cron on the R7800.
# The R7800 holds a decoy address (10.0.40.9) on the IoT network that nothing should ever use.
# /etc/nftables.d/50-tripwire.nft logs every packet sent to it with the prefix "TRIPWIRE: ".
# This script turns new log lines into a push (max one per source per hour) and keeps
# the last 50 events in /root/tripwire.txt for the status page.
CUR=/tmp/tripwire.cursor
LOG=/root/tripwire.txt
NAMES=/etc/dashboard/names
last=$(cat "$CUR" 2>/dev/null || echo 0)
EV=$(logread 2>/dev/null | awk -v last="$last" '
  /TRIPWIRE: / {
    ts = ""; if (match($0, /\[ *[0-9]+\.[0-9]+\]/)) { ts = substr($0, RSTART + 1, RLENGTH - 2); gsub(/ /, "", ts) }
    if (ts == "" || ts + 0 <= last + 0) next
    src = ""; proto = ""; dpt = ""; mac = ""
    for (i = 1; i <= NF; i++) {
      if ($i ~ /^SRC=/) src = substr($i, 5)
      else if ($i ~ /^PROTO=/) proto = substr($i, 7)
      else if ($i ~ /^DPT=/) dpt = substr($i, 5)
      else if ($i ~ /^MAC=/) { n = split(substr($i, 5), m, ":"); if (n >= 12) mac = m[7]":"m[8]":"m[9]":"m[10]":"m[11]":"m[12] }
    }
    print ts, src, proto, (dpt == "" ? "-" : dpt), (mac == "" ? "-" : tolower(mac))
  }')
[ -n "$EV" ] || exit 0
echo "$EV" | tail -n 1 | awk '{print $1}' > "$CUR"
echo "$EV" | while read -r ts src proto dpt mac; do
  [ -n "$src" ] || continue
  nm=$(grep "^$mac " "$NAMES" 2>/dev/null | head -n 1 | cut -d' ' -f2-)
  what="$proto"; [ "$dpt" != "-" ] && what="$proto port $dpt"; [ "$proto" = ICMP ] && what="a ping"
  echo "$(date '+%Y-%m-%d %H:%M') ${nm:-$src} ($src) $what" >> "$LOG"
  stamp=/tmp/tripwire.seen.$src
  if [ ! -f "$stamp" ] || [ $(( $(date +%s) - $(date -r "$stamp" +%s) )) -ge 3600 ]; then
    touch "$stamp"
    /root/push.sh "Tripwire" "${nm:-Unknown device} ($src) touched the IoT decoy: $what. Something on the IoT network may be scanning." "rotating_light" urgent &
  fi
done
tail -n 50 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
