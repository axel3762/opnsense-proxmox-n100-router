# Architecture: OPNsense on Proxmox with one Ethernet port

## The idea

One box thinks, one box talks to the devices.

- **The PN42 does the thinking.** OPNsense runs routing, firewall, DHCP, DNS, VPN and NAT. The N100 sits at 1–2 % CPU in normal use, and with Proxmox underneath I can back up the whole router before a change and restore it if it goes wrong.
- **The R7800 does Wi-Fi and ports.** It's a very well supported OpenWrt device with a proper Wi-Fi driver (ath10k, several SSIDs per radio, WPA3, DFS). It does no routing at all. Its firewall only protects the R7800 itself.
- **The old RT-AC3200 went to the cabin.** As a standalone router it's fine; its Wi-Fi limits (one SSID per radio, no WPA3) would have hurt more as the main access point at home.

I considered the opposite, the R7800 at the cabin and the AC3200 at home, but at home the access point's only job is Wi-Fi, and that's exactly where the R7800 is much better.

## WAN on a USB adapter

The PN42 has one Ethernet port. I ran it as "router on a stick" for two days (WAN as a VLAN on the same cable to the R7800), then moved WAN to a USB 3 adapter when it arrived:

- raw internet traffic never passes through the access point,
- a VLAN mistake on the R7800 can't expose the home network,
- internet keeps working even if the R7800 is off.

USB NICs have a bad reputation on FreeBSD, which is why the adapter is owned by **Proxmox** (Linux, `r8152` driver) and handed to OPNsense as a plain virtio NIC. OPNsense never sees USB.

If the adapter ever dies, plan B is a five-minute change: VLAN 10 back on the R7800's WAN port, and OPNsense's WAN NIC back on `vmbr0` tag 10.

## Networks

| VLAN | Name | Subnet | Gateway | Who |
|---|---|---|---|---|
| 20 | Home | 10.0.20.0/24 | 10.0.20.1 | PCs, phones, Proxmox (.2), R7800 (.3) |
| 30 | Lab | 10.0.30.0/24 | 10.0.30.1 | Docker container (.10) |
| 40 | IoT | 10.0.40.0/24 | 10.0.40.1 | TVs, plugs, printers; tripwire decoy at .9 |
| 50 | Guest | 10.0.50.0/24 | – | reserved, Wi-Fi off |

Address plan in every subnet: `.1–.9` network gear, `.10–.99` fixed reservations, `.100–.200` DHCP pool.

Firewall intent:

- **Home** may go anywhere, including into Lab and IoT.
- **Lab and IoT** get DNS from OPNsense and the internet, and nothing else. Their rules are: pass DNS to their own gateway, block `PrivateNets` (10/8, 172.16/12, 192.168/16), pass everything else.
- **Every network** is forced through OPNsense's DNS: port 53 is redirected to Unbound, and port 853 (DNS over TLS) out is blocked.

## Proxmox

```
nic0 (2.5G, built in) ── vmbr0 (VLAN aware) ── vmbr0.20 = 10.0.20.2 (Proxmox itself)
                                            ├─ OPNsense net0 tag 20 (LAN)
                                            ├─ OPNsense net2 tag 30 (LAB)
                                            ├─ OPNsense net3 tag 40 (IOT)
                                            └─ CT 101 tag 30
enx… (USB adapter) ───── vmbr1 ─────────────── OPNsense net1 (WAN, no tag)
```

RAM on 8 GB: Proxmox ~1 GB, OPNsense 2 GB fixed (it really uses ~30 %), Docker container capped at 4 GB (uses a few hundred MB), plus zram swap. Proxmox will show the OPNsense VM at ~100 % memory; that's FreeBSD using free RAM as cache, not a problem.

## The R7800

One bridge with VLAN filtering:

| Port / SSID | VLAN 20 | VLAN 30 | VLAN 40 |
|---|---|---|---|
| LAN1 (to the PN42) | tagged | tagged | tagged |
| LAN2–4 and the old WAN port | untagged | – | – |
| Home SSID (2.4 + 5 GHz, WPA3) | yes | – | – |
| IoT SSID (2.4 GHz, WPA2) | – | – | yes |

The R7800 has one management address, 10.0.20.3, and its firewall rejects everything else aimed at it. Since the tripwire was added it also holds the decoy 10.0.40.9, which logs and drops anything sent to it.

## Remote access and the cabin

Tailscale runs on OPNsense (plugin) and on the cabin router:

- OPNsense advertises 10.0.20.0/24 and 10.0.30.0/24 and is an exit node. IoT is deliberately not advertised.
- The cabin router advertises its own LAN. Both sides accept the other's routes, so devices at either site reach the other without running Tailscale themselves.
- Phones use OPNsense as exit node away from home, which also gives them the home DNS and blocklists.

Nothing is port-forwarded on the WAN.
