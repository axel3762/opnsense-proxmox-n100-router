# Troubleshooting OPNsense, Proxmox and OpenWrt

Everything below happened during the build. Most of it cost an evening; all of it is cheap to avoid once you know.

## Proxmox unreachable after a network change: wrong bridge port

**What happened:** after moving Proxmox to a VLAN, nothing could reach it. `ip -br link` showed `vmbr0 DOWN` and `vmbr0.20 LOWERLAYERDOWN`.

**Cause:** the config said `bridge-ports enp1s0`, copied from an example. Proxmox 9 pins interface names, so the real port was `nic0`.

**Lesson:** always check `ip -br link` before writing `/etc/network/interfaces`, and have a keyboard and screen ready the first time you change it.

## Wi-Fi connects but gets no IP address on a VLAN

**What happened:** every device on the IoT SSID failed to get online. Changing WPA2/WPA3 made no difference, and at one point the SSID vanished altogether.

**Cause:** OPNsense's Dnsmasq didn't have the IOT interface selected (or it wasn't applied). The R7800, the trunk and the Proxmox tags were all fine.

**How I found it:** by capturing hop by hop instead of guessing. `tcpdump` on the AP's Wi-Fi interface showed the DHCP request; `lan1` showed it leaving with VLAN 40; `nic0` on Proxmox showed it arriving. That left OPNsense.

**Lesson:** when it looks like a Wi-Fi problem, check whether the device actually associates (`iwinfo <iface> assoclist`). Often the Wi-Fi works, and it's DHCP that fails.

## Internet drops on every device: Dnsmasq DHCP stopped

**What happened:** a day later, every device lost internet, one by one.

**Cause:** Dnsmasq had stopped serving DHCP on LAN, and the leases simply expired over the morning. To make it more confusing, my PC still had a fixed troubleshooting address without a gateway, so it looked like a NAT problem.

**Lesson:** after any Dnsmasq change, check that all interfaces are still selected, and that the service runs. And remove temporary fixed addresses when you're done.

## OPNsense gets no WAN address after moving to a USB adapter

**What happened:** after moving WAN to the USB adapter, OPNsense got no address.

**Cause:** the GUI edit had removed the VLAN tag, but left the NIC on `vmbr0` instead of `vmbr1`. `bridge link | grep vmbr1` showed only the adapter, without `tap100i1`.

**Lesson:** after changing a VM NIC, verify with `qm config <id> | grep net` and `bridge link`. Fixing it with `qm set` (keeping the MAC) plus a full stop/start was quicker than another round in the GUI.

## OPNsense 26.x surprises

- **Outbound NAT is now "Source NAT".** The **+** button only appears in **Hybrid** mode. Don't pick Manual: it drops the automatic rules, and the whole house loses internet.
- **Some API endpoints are authorised only under their snake_case name.** `getArp` returned 403 while `get_arp` worked, with the same privilege. Try both before adding privileges.
- **The Tailscale plugin installed without the `tailscale` package.** "tailscaled does not exist in rc.d". Updating OPNsense, then reinstalling the plugin, fixed it.
- **The subnets moved** to their own *Advertised routes* page.

## OpenWrt: deleting a VLAN with uci in a loop

My first script to remove a VLAN from the R7800 looped over `@bridge-vlan[N]` and deleted one entry. OpenWrt renumbers anonymous sections, so the loop skipped the next one. Use `uci -X show` (real section names) whenever you delete inside a loop.

## The small ones

- The serial console in Proxmox (xterm.js) stayed blank. Everything could be done in the web GUI instead: *Firmware → Packages* to check installs, *Diagnostics → Services* to start things.
- OpenWrt's busybox has no `od`. Use `hexdump`, which the system scripts rely on anyway.
- Phones copying a command can turn `-` into a different dash. "IP address must be specified" from Windows `ping` was exactly that.
- Proxmox shows the OPNsense VM at ~100 % RAM. Inside, it's about 30 %; the rest is cache.
