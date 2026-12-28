# Installation guide: OPNsense on Proxmox with an OpenWrt access point

The order I'd do it in again, with the steps that matter. It assumes you're comfortable in a shell. Values are mine; replace them with yours.

## Contents

- [1. Proxmox on the PN42](#1-proxmox-on-the-pn42)
- [2. OPNsense VM](#2-opnsense-vm)
- [3. R7800 as access point](#3-r7800-as-access-point)
- [4. The switch-over](#4-the-switch-over)
- [5. WAN on the USB adapter](#5-wan-on-the-usb-adapter)
- [6. Tailscale](#6-tailscale)
- [7. Dashboard and access control](#7-dashboard-and-access-control)

## 1. Proxmox on the PN42

1. In the BIOS: enable VT-x/VT-d, and set **Power On after Power Failure**. A router that stays off after a power cut is no router.
2. Install Proxmox VE (ext4 is fine on 8 GB; ZFS wants more RAM).
3. Disable the enterprise repositories (both `pve` and `ceph`) and add **No-Subscription**, otherwise `apt update` fails with 401.
4. Turn on zram swap:

```
apt install -y systemd-zram-generator
printf '[zram0]\nzram-size = ram / 4\ncompression-algorithm = zstd\nswap-priority = 100\n' > /etc/systemd/zram-generator.conf
systemctl daemon-reload && systemctl start systemd-zram-setup@zram0.service
```

5. Two-factor login for `root@pam`, with recovery keys stored somewhere safe.

## 2. OPNsense VM

Created from the shell; the serial image means the installer runs in a text console:

```
qm create 100 --name opnsense --machine q35 --ostype other \
  --cores 2 --cpu host --memory 2048 --balloon 0 --scsihw virtio-scsi-single \
  --scsi0 local-lvm:32,discard=on,ssd=1 \
  --net0 virtio,bridge=vmbr0,firewall=0 --net1 virtio,bridge=vmbr1,firewall=0 \
  --serial0 socket --vga serial0 --agent enabled=1 --onboot 1 --startup order=1
qm set 100 --scsi1 local-lvm:0,import-from=/root/OPNsense-26.7-serial-amd64.img
qm set 100 --boot order=scsi1
```

Install to the 32 GB disk (UFS), then detach the installer disk and boot from `scsi0`. In the setup wizard:

- DNS: Quad9, and untick "allow DNS servers to be overridden by DHCP on WAN".
- WAN: DHCP. Untick *block private networks* only while you're behind another router.
- Then: DNS over TLS to Quad9 (`dns.quad9.net`, port 853), blocklists (HaGeZi Multi PRO + Threat Intelligence), a nightly cron job for "Update Unbound DNSBLs", and web GUI on LAN only.

## 3. R7800 as access point

Flash OpenWrt with the factory image through Netgear's own web updater. Set a root password, SSH keys, and your Home and IoT Wi-Fi in LuCI first. Then run [`scripts/r7800-ap.sh`](../scripts/r7800-ap.sh) with only a PC connected to LAN2. It keeps your SSIDs and keys, builds the VLAN bridge, and moves management to 10.0.20.3. Read the header of the script before you run it. It expects the IoT network to be a Wi-Fi section named `iot`, and it sets up VLAN 10 for the time before the USB adapter; step 5 removes that again.

After it reboots, give the PC a fixed 10.0.20.50/24 to reach it, until OPNsense hands out addresses.

## 4. The switch-over

This is the step that cuts the internet, so do it when you have an hour.

1. Back up the VM and the OPNsense config.
2. Make `vmbr0` VLAN aware, and give the OPNsense NICs their tags (LAN 20, WAN 10 while still router-on-a-stick).
3. Move Proxmox to `vmbr0.20`. **Check the port name first** (`ip -br link`); mine was `nic0`, not the `enp1s0` that every guide shows.

```
auto vmbr0
iface vmbr0 inet manual
        bridge-ports nic0
        bridge-stp off
        bridge-fd 0
        bridge-vlan-aware yes
        bridge-vids 2-4094

auto vmbr0.20
iface vmbr0.20 inet static
        address 10.0.20.2/24
        gateway 10.0.20.1
```

4. Recable, set OPNsense's LAN to 10.0.20.1 from the console, then DHCP for LAN in Dnsmasq.
5. Add the LAB and IOT interfaces, their DHCP ranges, and their three firewall rules each.

**Dnsmasq gotcha:** under *Services → Dnsmasq DNS & DHCP → General*, every interface that should get DHCP must be selected, and you must click Apply. Set *Listen port* to 0 (Unbound does DNS), and add DHCP option 6 (dns-server) per interface, so clients actually learn their DNS server.

## 5. WAN on the USB adapter

1. Plug the adapter in and find its name and driver:

```
for i in /sys/class/net/*; do d=$(readlink $i/device/driver 2>/dev/null); case "$d" in *r8152*|*cdc_ncm*) echo "$(basename $i) -> $(basename $d)";; esac; done
```

   You want `r8152`. `cdc_ncm` works, but it's the generic driver, and less stable.

2. Put it in `vmbr1`, then move OPNsense's WAN NIC there. Keep the MAC, so the ISP sees the same device:

```
qm set 100 --net1 virtio=$(qm config 100 | sed -n 's/^net1: virtio=\([^,]*\).*/\1/p'),bridge=vmbr1
qm shutdown 100 && qm start 100
bridge link | grep vmbr1     # expect the adapter AND tap100i1
```

3. Move the internet cable from the R7800 to the USB adapter.
4. On the R7800, remove VLAN 10 and turn the old WAN port into a home network port:

```sh
sec() { uci -X show network | sed -n "s/^network\.\([^.]*\)\.vlan='$1'$/\1/p"; }
s10=$(sec 10); s20=$(sec 20); echo "$s10 $s20"    # must print two names
uci delete network.$s10
uci add_list network.$s20.ports='wan:u*'
uci changes network                               # look before you commit
uci commit network && service network reload
```

## 6. Tailscale

- Update OPNsense first, then install `os-tailscale`. Check under *System → Firmware → Packages* that the `tailscale` package itself is there, not just the plugin.
- Settings: enable, advertise exit node, accept DNS **off**, accept subnet routes **on** if you link another site.
- *Advertised routes*: your home and lab subnets.
- Assign `tailscale0` as an interface, and add a pass rule on it.
- *Source NAT* (Outbound NAT): switch to **Hybrid**, and add WAN, source `100.64.0.0/10` → interface address. Without it, the exit node can't send traffic out.
- Unbound access list: allow `100.64.0.0/10`.
- In the Tailscale admin: approve the routes and the exit node, disable key expiry, and set OPNsense's tailnet IP as the DNS server with override.

## 7. Dashboard and access control

See [status-page.md](status-page.md) and [access-control.md](access-control.md).
