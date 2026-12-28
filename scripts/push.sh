#!/bin/sh
# push.sh TITLE MESSAGE [TAGS] [PRIORITY] - push to the family ntfy topic (same topic as reminders)
T=$(cat /root/remind-topic 2>/dev/null)
[ -n "$T" ] || { logger -t push "no ntfy topic in /root/remind-topic"; exit 1; }
for i in 1 2 3; do
  curl -s -m 15 -H "Title: $1" -H "Tags: ${3:-bell}" -H "Priority: ${4:-high}" -d "$2" "https://ntfy.sh/$T" >/dev/null 2>&1 &&
    { logger -t push "sent: $1 - $2"; exit 0; }
  sleep 20
done
logger -t push "FAILED: $1 - $2"
