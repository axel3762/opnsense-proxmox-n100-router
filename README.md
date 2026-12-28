# OPNsense on Proxmox: Intel N100 mini PC router with an OpenWrt access point

A complete home router and homelab on one small **Intel N100 mini PC** (ASUS PN42): **OPNsense** virtualized on **Proxmox VE**, a second network port over **USB 2.5G Ethernet**, and a **Netgear R7800 on OpenWrt** as VLAN switch and Wi-Fi access point. It comes with VLANs for IoT and lab, encrypted DNS, Tailscale without open ports, scheduled internet access per device, and a custom **network dashboard**.

![OPNsense](https://img.shields.io/badge/OPNsense-26.7-D94F00?logo=opnsense&logoColor=white)
![Proxmox VE](https://img.shields.io/badge/Proxmox%20VE-9.3-E57000?logo=proxmox&logoColor=white)
![OpenWrt](https://img.shields.io/badge/OpenWrt-25.12-00B5E2?logo=openwrt&logoColor=white)
![Shell](https://img.shields.io/badge/shell-POSIX%20sh-4EAA25?logo=gnubash&logoColor=white)
![License](https://img.shields.io/badge/license-MIT-blue)

<p align="center">
  <img src="screenshots/overview.png" width="62%" alt="Home network dashboard showing OPNsense, Proxmox and OpenWrt health">
  &nbsp;
  <img src="screenshots/phone.png" width="27%" alt="Home network dashboard on a phone">
</p>

## Highlights

| | |
|---|---|
| **OPNsense in a VM** | Router, firewall, DHCP and DNS on Proxmox, with 2 GB RAM. The whole router can be backed up and restored like any other VM. |
| **Router with one Ethernet port** | WAN on a USB 3 to 2.5G adapter (Realtek RTL8156). Proxmox handles the USB driver, so OPNsense only sees a normal network card. |
| **VLANs for home, IoT and lab** | Smart plugs, TVs and test containers get internet and nothing else. |
| **Encrypted DNS and ad blocking** | Unbound with DNS over TLS to Quad9 and HaGeZi blocklists. No extra server needed. |
| **Remote access, no open ports** | Tailscale subnet router and exit node, plus a link to a second site. |
| **Internet schedule and parental controls** | Pause the internet on a schedule or with one button, or set a device to Always / Normal / Off. Enforced by OPNsense firewall rules. |
| **Attack map** | Blocked connection attempts from the internet on a world map, with countries looked up locally. |
| **IoT tripwire** | A decoy address on the IoT network. If something touches it, a push goes to the phone. |
| **Wi-Fi heatmap** | Tap where you stand on a floor plan, and the access point measures the phone's signal. |

## Hardware

| | |
|---|---|
| Router and server | ASUS PN42 mini PC: Intel N100, 4 cores, 8 GB RAM, 256 GB NVMe, one 2.5G port |
| WAN port | USB 3 to 2.5G Ethernet adapter, Realtek RTL8156, `r8152` driver |
| Access point and switch | Netgear Nighthawk X4S R7800: 512 MB RAM, 5 gigabit ports, OpenWrt |
| Line | 250 Mbit/s, DHCP on WAN |
| Second site | ASUS RT-AC3200 on OpenWrt, see [openwrt-rt-ac3200](https://github.com/axel3762/openwrt-rt-ac3200) |

```
wall ── USB 2.5G adapter ── PN42 (Proxmox) ── built-in port ══ VLANs 20/30/40 ══ R7800 (OpenWrt)
                             ├─ VM 100  OPNsense                                  ├─ wired home network
                             └─ CT 101  Docker lab                                └─ Wi-Fi: Home, IoT
```

| VLAN | Network | Subnet | Access |
|---|---|---|---|
| 20 | Home | `10.0.20.0/24` | everything |
| 30 | Lab | `10.0.30.0/24` | internet only |
| 40 | IoT | `10.0.40.0/24` | internet only |

The reasons behind it are in [architecture.md](docs/architecture.md).

## Repository layout

```
.
├── docs/
│   ├── installation.md        # Proxmox → OPNsense → VLANs → USB WAN → Tailscale
│   ├── architecture.md        # network design, addresses, and why
│   ├── access-control.md      # internet schedule and per-device control
│   ├── status-page.md         # dashboard, API keys, security model
│   ├── maintenance.md         # updates, backups, diagnostics
│   └── troubleshooting.md     # problems met and their fixes
├── www/
│   ├── home.html              # the dashboard        -> /www/home.html
│   ├── home-map.svg           # world map            -> /www/home-map.svg
│   └── cgi-bin/home-status    # its JSON endpoint    -> /www/cgi-bin/home-status
├── scripts/
│   ├── r7800-ap.sh            # OpenWrt router → VLAN switch + access point
│   ├── install-dashboard.sh   # installs the dashboard and its jobs
│   ├── inetctl.sh             # internet schedule and per-device control
│   ├── attackmap.sh           # reads the OPNsense firewall log
│   ├── tripwire.sh            # alerts from the IoT decoy (+ 50-tripwire.nft)
│   ├── netcheck.sh            # outage log
│   ├── remind.sh, push.sh     # phone notifications with ntfy
│   └── dash-probe.sh, ctl-probe.sh   # test the API keys
├── config/
│   ├── interfaces.example     # Proxmox network config
│   ├── secrets.example        # format of the API key file
│   └── crontab.example
└── screenshots/
```

## Quick start

The full build is described step by step in **[docs/installation.md](docs/installation.md)**. To add only the dashboard to an existing OPNsense, Proxmox and OpenWrt setup, create the [API keys](docs/status-page.md#api-keys) first, then run:

```sh
# on the OpenWrt access point
cd /tmp
wget -O repo.tar.gz https://github.com/<user>/<repo>/archive/refs/heads/main.tar.gz
tar xzf repo.tar.gz && cd <repo>-main

sh scripts/install-dashboard.sh
```

Then open **`https://10.0.20.3/home.html`**.

The scripts use my addresses and VLAN numbers (`10.0.20.x`, `10.0.40.9`, `br-lan.40`). Change them to match your own network before you run anything.

## Design principles

- **Nothing exposed to the internet.** There are no port forwards, and remote access is Tailscale only.
- **One job per box.** OPNsense routes. The access point does Wi-Fi and switching.
- **Least privilege.** The dashboard reads with view-only keys. A separate key can edit firewall aliases, and nothing else uses it.
- **Manual updates.** The dashboard checks for updates but never installs them.
- **Small footprint.** POSIX sh, BusyBox, `curl` and OpenWrt's own `jshn`/`jsonfilter`. No Python, Node or database.
- **Safe to re-run.** The dashboard installer keeps keys, names, schedule and password.

## Security notes

- Anyone on the home network or tailnet can open the dashboard. Changes need a password. See [status-page.md → Security model](docs/status-page.md#security-model).
- The internet schedule is a household tool, not a security barrier. Its [known limits](docs/access-control.md#limits-worth-knowing) are documented.
- Backups contain secrets. They are excluded by `.gitignore`.
- No credentials, keys or personal identifiers are stored in this repository. Values you must supply are shown as `<PLACEHOLDERS>`, and the screenshots use sample data.

## Credits & licensing

* Platform: [OPNsense](https://opnsense.org) (BSD-2-Clause), [Proxmox VE](https://www.proxmox.com) (AGPL-3.0), [OpenWrt](https://openwrt.org) (GPL-2.0).
* Services: [Tailscale](https://github.com/tailscale/tailscale) (BSD-3-Clause), [ntfy](https://github.com/binwiederhier/ntfy) (Apache-2.0 / GPL-2.0), [HaGeZi DNS blocklists](https://github.com/hagezi/dns-blocklists) (GPL-3.0), [Quad9](https://quad9.net), [Dockge](https://github.com/louislam/dockge) and [Uptime Kuma](https://github.com/louislam/uptime-kuma) (MIT).
* Map: [Natural Earth](https://www.naturalearthdata.com) (public domain). IP to country data by [DB-IP](https://db-ip.com) (CC BY 4.0), downloaded at runtime.
* The dashboard grew out of the status page in [openwrt-rt-ac3200](https://github.com/axel3762/openwrt-rt-ac3200), which credits [ImAthanasia/rt-ac3200-openwrt](https://github.com/imathanasia/rt-ac3200-openwrt) (MIT) for the original idea.
* This repository's scripts, dashboard, configs and documentation: [MIT](LICENSE).

No firmware images or third-party binaries are redistributed here; every component keeps its own license.

## Disclaimer

This project is shared for educational and personal use, **as is, without warranty of any kind**. Flashing firmware, changing router settings or running these scripts can brick your device, void its warranty, break your internet connection or expose your network if misconfigured. **You use everything here entirely at your own risk.**

The author accepts **no responsibility or liability** for any damage, data loss, downtime, security incident, or misuse arising from this repository or anything derived from it. You are responsible for checking that your use complies with the laws and regulations where you live, and with the terms of your internet provider and of any services you connect to.

Not affiliated with ASUS, Netgear, Intel, Deciso, Proxmox, OpenWrt or Tailscale. See [LICENSE](LICENSE) for the full terms.
