#!/bin/sh
# inetctl.sh - internet control for the home network (VLAN 20). Runs on the R7800.
#
#   inetctl.sh apply              make OPNsense match the wanted state (cron, every minute)
#   inetctl.sh on | off           turn home internet on / off now
#   inetctl.sh mode MAC MODE      MODE = always | normal | off
#   inetctl.sh status             one line: paused reason until next   (epochs, 0 = none)
#   inetctl.sh selftest           check the OPNsense aliases and API access
#
# Enforced in OPNsense by three aliases used in firewall rules at the top of LAN (and IOT):
#   NetAlways (MAC)  -> pass        NetOff (MAC) -> block internet    NetPause (network) -> block internet
# Only aliases change here; the rules themselves are never touched.
. /usr/share/libubox/jshn.sh
. /etc/dashboard/secrets

D=/etc/dashboard
MODES=$D/modes        # lines: "mac always|off"   (normal = not listed)
SCHED=$D/schedule     # lines: "on days from to"  e.g. "1 12345 22:30 07:00"  (days 1=Mon .. 7=Sun)
MANUAL=$D/manual      # "off"  or  "on <epoch>"  or empty (= follow schedule)
WARN=$D/warn          # minutes before a scheduled pause to push a warning (0 or missing = off)
APPLIED=/tmp/inetctl.applied
STATUS=/tmp/inetctl.result
OPN=https://10.0.20.1
LANNET=10.0.20.0/24
PH_MAC=02:00:00:00:00:00   # placeholder: OPNsense lists are never left empty
PH_NET=192.0.2.1/32
touch "$MODES" "$SCHED" "$MANUAL"

api() {  # METHOD PATH [JSON]
  if [ "$1" = GET ]; then curl -sk -m 15 -u "$OPNCTL_KEY:$OPNCTL_SECRET" "$OPN$2"; return; fi
  b=$3; [ -n "$b" ] || b='{}'
  curl -sk -m 15 -u "$OPNCTL_KEY:$OPNCTL_SECRET" -X "$1" -H 'Content-Type: application/json' -d "$b" "$OPN$2"
}
ro_get() { curl -sk -m 8 -u "$OPN_KEY:$OPN_SECRET" "$OPN$1"; }

# ---------------------------------------------------------------- schedule maths
mins() { echo "$1" | awk -F: '{print $1 * 60 + $2}'; }
# in_window ENTRY_DAYS FROM TO -> 0 if now is inside
in_window() {
  dow=$(date +%u); y=$(( (dow + 5) % 7 + 1 )); nm=$(mins "$(date +%H:%M)")
  s=$(mins "$2"); e=$(mins "$3")
  case "$1" in *"$dow"*) td=1 ;; *) td=0 ;; esac
  case "$1" in *"$y"*) yd=1 ;; *) yd=0 ;; esac
  if [ "$s" -lt "$e" ]; then
    [ $td = 1 ] && [ "$nm" -ge "$s" ] && [ "$nm" -lt "$e" ] && return 0
  else
    [ $td = 1 ] && [ "$nm" -ge "$s" ] && return 0
    [ $yd = 1 ] && [ "$nm" -lt "$e" ] && return 0
  fi
  return 1
}
# epoch of DATE(YYYY-MM-DD) HH:MM
at() { date -d "$1 $2" +%s 2>/dev/null; }
day() { date -d "@$(( $(date -d "$(date +%F) 12:00" +%s) + $1 * 86400 ))" +%F; }   # today + N days
dow_of() { date -d "$1 12:00" +%u; }

# boundaries: print "start_epoch end_epoch" for every window from yesterday to 8 days ahead
windows() {
  while read -r on days from to; do
    [ "$on" = 1 ] || continue
    n=-1
    while [ $n -le 8 ]; do
      d=$(day $n)
      case "$days" in *"$(dow_of "$d")"*)
        st=$(at "$d" "$from")
        if [ "$(mins "$from")" -lt "$(mins "$to")" ]; then en=$(at "$d" "$to"); else en=$(at "$(day $((n + 1)))" "$to"); fi
        echo "$st $en" ;;
      esac
      n=$((n + 1))
    done
  done < "$SCHED"
}

scheduled() {
  while read -r on days from to; do
    [ "$on" = 1 ] && in_window "$days" "$from" "$to" && return 0
  done < "$SCHED"
  return 1
}

# wanted state -> sets PAUSED REASON UNTIL NEXT
wanted() {
  now=$(date +%s); read -r m mu < "$MANUAL"
  W=$(windows)
  UNTIL=0
  if [ "$m" = off ]; then PAUSED=1; REASON=manual
  elif [ "$m" = on ] && [ "${mu:-0}" -gt "$now" ]; then PAUSED=0; REASON=override; UNTIL=$mu
  elif scheduled; then PAUSED=1; REASON=schedule
    UNTIL=$(echo "$W" | awk -v t="$now" '$1 <= t && $2 > t { if ($2 > u) u = $2 } END { print u + 0 }')
  else PAUSED=0; REASON=none; fi
  # next scheduled pause start in the future
  NEXT=$(echo "$W" | awk -v t="$now" '$1 > t { if (!n || $1 < n) n = $1 } END { print n + 0 }')
}

# ---------------------------------------------------------------- OPNsense
uuid_of() {
  f=/tmp/inetctl.uuid.$1
  [ -s "$f" ] || api GET "/api/firewall/alias/getAliasUUID/$1" | jsonfilter -e '@.uuid' > "$f" 2>/dev/null
  cat "$f" 2>/dev/null
}
# set_alias NAME TYPE "item item ..."  -> 0 on success
set_alias() {
  u=$(uuid_of "$1"); [ -n "$u" ] || { echo "alias $1 not found"; return 1; }
  content=$(echo "$3" | tr ' ' '\n' | grep -v '^$')
  json_init
  json_add_object alias
  json_add_string enabled 1
  json_add_string name "$1"
  json_add_string type "$2"
  json_add_string content "$content"
  json_close_object
  r=$(api POST "/api/firewall/alias/setItem/$u" "$(json_dump)")
  echo "$r" | grep -q '"saved"' || { echo "saving $1 failed: $(echo "$r" | head -c 200)"; rm -f "/tmp/inetctl.uuid.$1"; return 1; }
}
# IPs on the home network currently seen for these MACs (from the read-only ARP table)
ips_for() {  # "mac mac ..." or "*" for every LAN device
  ro_get /api/diagnostics/interface/get_arp | tr '{' '\n' | sed -n 's/.*"mac": *"\([^"]*\)".*"ip": *"\([^"]*\)".*/\1 \2/p; s/.*"ip": *"\([^"]*\)".*"mac": *"\([^"]*\)".*/\2 \1/p' |
    tr 'A-F' 'a-f' | awk -v want=" $1 " '$2 ~ /^10\.0\.(20|40)\./ { if (want == " * " || index(want, " " $1 " ")) print $2 }' | sort -u
}
kill_ip() { api POST /api/diagnostics/firewall/kill_states "{\"filter\":\"$1\"}" >/dev/null 2>&1; }

# push "Internet pauses at HH:MM" WARN minutes before the next scheduled pause (once per pause)
warn_check() {
  w=$(cat "$WARN" 2>/dev/null); case "$w" in ''|*[!0-9]*) return ;; esac
  [ "$w" -gt 0 ] && [ "$PAUSED" = 0 ] && [ "${NEXT:-0}" -gt 0 ] || return
  left=$(( NEXT - $(date +%s) ))
  [ "$left" -gt 0 ] && [ "$left" -le $(( w * 60 )) ] || return
  [ "$(cat /tmp/inetctl.warned 2>/dev/null)" = "$NEXT" ] && return
  echo "$NEXT" > /tmp/inetctl.warned
  /root/push.sh "Internet pauses soon" "Internet pauses at $(date -d "@$NEXT" +%H:%M) - in $(( (left + 59) / 60 )) min." "crescent_moon" default </dev/null >/dev/null 2>&1 &
}

apply() {
  wanted
  warn_check
  always=$(awk '$2 == "always" {print $1}' "$MODES" | sort | tr '\n' ' ')
  off=$(awk '$2 == "off" {print $1}' "$MODES" | sort | tr '\n' ' ')
  if [ "$PAUSED" = 1 ]; then pause=$LANNET; else pause=$PH_NET; fi
  a_pause=""; a_always=""; a_off=""
  [ -f "$APPLIED" ] && read -r a_pause a_always a_off < "$APPLIED"
  want_always=$(echo "${always:-$PH_MAC}" | sed 's/ *$//; s/ /,/g')
  want_off=$(echo "${off:-$PH_MAC}" | sed 's/ *$//; s/ /,/g')
  [ "$1" != force ] && [ "$a_pause" = "$pause" ] && [ "$a_always" = "$want_always" ] && [ "$a_off" = "$want_off" ] && return 0

  err=""
  [ "$a_always" = "$want_always" ] || set_alias NetAlways mac "$(echo "$want_always" | tr ',' ' ')" || err="$err NetAlways"
  [ "$a_off" = "$want_off" ]       || set_alias NetOff mac "$(echo "$want_off" | tr ',' ' ')" || err="$err NetOff"
  [ "$a_pause" = "$pause" ]        || set_alias NetPause network "$pause" || err="$err NetPause"
  r=$(api POST /api/firewall/alias/reconfigure)
  echo "$r" | grep -q '"ok"' || err="$err reconfigure"
  if [ -n "$err" ]; then
    echo "$(date +%s) error$err" > "$STATUS"; logger -t inetctl "apply failed:$err"; return 1
  fi
  echo "$pause $want_always $want_off" > "$APPLIED"
  echo "$(date +%s) ok" > "$STATUS"
  logger -t inetctl "applied: home internet $([ "$PAUSED" = 1 ] && echo paused || echo on) ($REASON)"

  # cut ongoing connections of devices that just lost internet
  if [ "$PAUSED" = 1 ] && [ "$a_pause" != "$pause" ]; then
    keep=" $(ips_for "$always" | tr '\n' ' ') "
    for ip in $(ips_for "*" | grep '^10\.0\.20\.'); do
      last=${ip##*.}; [ "$last" -lt 10 ] && continue
      case "$keep" in *" $ip "*) continue ;; esac
      kill_ip "$ip"
    done
  fi
  newly=""
  for m in $off; do case ",$a_off," in *",$m,"*) ;; *) newly="$newly $m" ;; esac; done
  [ -n "$newly" ] && for ip in $(ips_for "$newly"); do kill_ip "$ip"; done
  return 0
}

case "$1" in
  apply) apply "$2" ;;
  off) echo off > "$MANUAL"; apply ;;
  on)
    wanted
    if [ "$REASON" = manual ] || [ "$REASON" = schedule ]; then
      : > "$MANUAL"
      if scheduled; then
        W=$(windows); now=$(date +%s)
        u=$(echo "$W" | awk -v t="$now" '$1 <= t && $2 > t { if ($2 > u) u = $2 } END { print u + 0 }')
        echo "on $u" > "$MANUAL"
      fi
    fi
    apply ;;
  mode)
    mac=$(echo "$2" | tr 'A-F' 'a-f')
    echo "$mac" | grep -qE '^([0-9a-f]{2}:){5}[0-9a-f]{2}$' || { echo "bad mac"; exit 1; }
    grep -v "^$mac " "$MODES" > "$MODES.new"
    case "$3" in always|off) echo "$mac $3" >> "$MODES.new" ;; normal) ;; *) rm -f "$MODES.new"; echo "bad mode"; exit 1 ;; esac
    mv "$MODES.new" "$MODES"; apply ;;
  status) wanted; echo "$PAUSED $REASON $UNTIL $NEXT" ;;
  selftest)
    for a in NetAlways NetOff NetPause; do
      rm -f "/tmp/inetctl.uuid.$a"
      u=$(uuid_of "$a"); echo "  $a: ${u:-NOT FOUND}"
    done
    rm -f "$APPLIED"
    if apply force; then echo "  write test: ok (lists updated in OPNsense)"; else echo "  write test: FAILED - $(cat "$STATUS")"; fi
    r=$(api POST /api/diagnostics/firewall/kill_states '{"filter":"192.0.2.1"}')
    echo "  cut connections: $(echo "$r" | head -c 120)" ;;
  *) echo "usage: $0 apply|on|off|mode MAC MODE|status|selftest"; exit 1 ;;
esac
