#!/bin/sh
# netcheck.sh - runs every minute from cron on the R7800.
# Records when the internet goes down and comes back in /root/outages.txt (last 50 events).
# Writes to flash only when the state changes.
STATE=/tmp/netcheck.state
LOG=/root/outages.txt
if ping -c 2 -W 2 9.9.9.9 >/dev/null 2>&1 || ping -c 2 -W 2 1.1.1.1 >/dev/null 2>&1; then NOW=up; else NOW=down; fi
OLD=$(cat "$STATE" 2>/dev/null || echo up)
echo "$NOW" > "$STATE"
[ "$NOW" = "$OLD" ] && exit 0
if [ "$NOW" = down ]; then
  date +%s > /tmp/netcheck.since
  MSG="Internet down"
else
  S=$(cat /tmp/netcheck.since 2>/dev/null || date +%s)
  MSG="Internet back after about $(( ($(date +%s) - S) / 60 )) min"
fi
logger -t netcheck "$MSG"
echo "$(date '+%Y-%m-%d %H:%M') $MSG" >> "$LOG"
tail -n 50 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
