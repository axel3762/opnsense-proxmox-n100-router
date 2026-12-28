#!/bin/sh
# r7800-ap.sh (v2.1) - turn the R7800 (OpenWrt 25.12) from a router into a VLAN switch + Wi-Fi access point
#
# Keeps what is already set up: hostname, time zone, root password, SSH keys and
# dropbear settings (Interface='lan'), LuCI HTTPS, the Home and IoT SSIDs with their
# passwords and encryption (WPA3-only Home, sae-mixed IoT), radio channels.
#
# Port map (one bridge, VLAN filtering):
#   wan    -> internet cable from the wall VLAN 10 untagged (OPNsense WAN)
#   lan1   -> PN42 2.5G port (trunk)     VLAN 10,20,30,40,50 tagged
#   lan2-4 -> wired devices              VLAN 20 untagged (trusted LAN)
# Wi-Fi:
#   Home  (existing default_radio0 + default_radio1) -> VLAN 20
#   IoT   (existing wireless.iot)                    -> VLAN 40
#   Guest (new, 5 GHz, isolated, starts DISABLED)    -> VLAN 50
# The R7800 itself: 10.0.20.3 on VLAN 20 only, gateway + DNS 10.0.20.1 (OPNsense).
# No DHCP, no routing. Firewall stays on: everything to the AP itself is rejected
# except from VLAN 20. Bridged traffic between ports/Wi-Fi is not affected.
#
# Before running: do any apk installs/upgrades first - after the reboot the AP has
# no internet until OPNsense is connected.
# Run:   sh /tmp/r7800-ap.sh      (saves a backup, then reboots)
# After: PC on LAN2-4 with fixed IP 10.0.20.50/24, then https://10.0.20.3

set -u
fail() { echo "ERROR: $1 - nothing saved."; uci revert network; uci revert wireless; uci revert dhcp; uci revert firewall; exit 1; }

echo "=== Checks"
uci -q get wireless.default_radio0 >/dev/null || fail "wireless.default_radio0 not found"
uci -q get wireless.default_radio1 >/dev/null || fail "wireless.default_radio1 not found"
uci -q get wireless.iot >/dev/null            || fail "wireless.iot not found"
R5=''
for r in radio0 radio1; do [ "$(uci -q get wireless.$r.band)" = 5g ] && R5=$r; done
[ -n "$R5" ] || fail "no 5 GHz radio found"
echo "    5 GHz radio: $R5"
[ "$(uci -q get wireless.iot.ssid)" != "$(uci -q get wireless.default_radio0.ssid)" ] || fail "the IoT SSID has the same name as the Home SSID - rename it in LuCI first"

echo "=== Backup of the current config: /tmp/before-vlan.tar.gz"
sysupgrade -b /tmp/before-vlan.tar.gz || fail "backup failed"

echo "=== Switch: one bridge with VLANs"
uci -q delete network.wan
uci -q delete network.wan6
uci -q delete network.iot
uci -q delete network.lan
while uci -q delete network.@device[0]; do :; done
while uci -q delete network.@bridge-vlan[0]; do :; done

uci set network.br=device
uci set network.br.name='br-lan'
uci set network.br.type='bridge'
for p in lan1 lan2 lan3 lan4 wan; do uci add_list network.br.ports="$p"; done

addvlan() {
  s=$(uci add network bridge-vlan)
  uci set network.$s.device='br-lan'
  uci set network.$s.vlan="$1"; shift
  for p in "$@"; do uci add_list network.$s.ports="$p"; done
}
addvlan 10 'wan:u*' 'lan1:t'
addvlan 20 'lan1:t' 'lan2:u*' 'lan3:u*' 'lan4:u*'
addvlan 30 'lan1:t'
addvlan 40 'lan1:t'
addvlan 50 'lan1:t'

echo "=== Management address on VLAN 20"
uci set network.lan=interface
uci set network.lan.device='br-lan.20'
uci set network.lan.proto='static'
uci set network.lan.ipaddr='10.0.20.3'
uci set network.lan.netmask='255.255.255.0'
uci set network.lan.gateway='10.0.20.1'
uci add_list network.lan.dns='10.0.20.1'

# Wi-Fi attachment points, no IP address
for n in iot:40 guest:50; do
  uci set network.${n%%:*}=interface
  uci set network.${n%%:*}.proto='none'
  uci set network.${n%%:*}.device="br-lan.${n##*:}"
done

echo "=== No DHCP on the AP (dnsmasq stays only as the AP's own DNS forwarder)"
uci -q delete dhcp.iot
uci set dhcp.lan=dhcp
uci set dhcp.lan.interface='lan'
uci set dhcp.lan.ignore='1'
uci -q delete dhcp.lan.dhcpv6
uci -q delete dhcp.lan.ra
uci -q delete dhcp.wan
service odhcpd disable 2>/dev/null

echo "=== Firewall: only VLAN 20 may talk to the AP itself"
while uci -q delete firewall.@zone[0]; do :; done
while uci -q delete firewall.@forwarding[0]; do :; done
while uci -q delete firewall.@rule[0]; do :; done
while uci -q delete firewall.@redirect[0]; do :; done
uci set firewall.@defaults[0].input='REJECT'
uci set firewall.@defaults[0].output='ACCEPT'
uci set firewall.@defaults[0].forward='REJECT'
z=$(uci add firewall zone)
uci set firewall.$z.name='lan'
uci add_list firewall.$z.network='lan'
uci set firewall.$z.input='ACCEPT'
uci set firewall.$z.output='ACCEPT'
uci set firewall.$z.forward='REJECT'

echo "=== Wi-Fi: keep Home + IoT, add Guest (disabled until you set its password in LuCI)"
uci set wireless.default_radio0.network='lan'
uci set wireless.default_radio1.network='lan'
uci set wireless.iot.network='iot'
HOME_SSID=$(uci -q get wireless.default_radio1.ssid)
uci set wireless.guest=wifi-iface
uci set wireless.guest.device="$R5"
uci set wireless.guest.mode='ap'
uci set wireless.guest.network='guest'
uci set wireless.guest.ssid="${HOME_SSID}-Guest"
uci set wireless.guest.encryption='sae-mixed'
uci set wireless.guest.ieee80211w='1'
uci set wireless.guest.isolate='1'
uci set wireless.guest.disabled='1'

echo "=== Saving and rebooting"
uci commit
echo "Done. After the reboot: PC on LAN2-4, fixed IP 10.0.20.50/24, then https://10.0.20.3"
sleep 2
reboot
