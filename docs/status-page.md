# Status page: one dashboard for OPNsense, Proxmox and OpenWrt

A single page served by the R7800 at `https://10.0.20.3/home.html`. It's the successor to the status page on my RT-AC3200, with the same look and the same reminder system, but it now covers three boxes instead of one.

| Tab | What's on it |
|---|---|
| **Overview** | Internet status, WAN IP, live speed, latency, an ad-blocking self-test, outages, health cards for Proxmox, OPNsense and the R7800, and app links with status dots |
| **Devices** | Everything online, grouped by network, with Wi-Fi band and signal, fixed or automatic address, and a name you can set |
| **Access** | The internet switch, the schedule, and Always / Normal / Off per device ([access-control.md](access-control.md)) |
| **Security** | Blocked internet attempts today, a world map, top countries and ports, latest attempts, tripwire events |
| **Wi-Fi** | The heatmap |
| **Reminders** | Phone pushes via ntfy, daily or every N days |
| **Updates** | Update checks for the R7800 (apk) and Proxmox (apt). It only checks; nothing is installed. |

<p align="center">
  <img src="../screenshots/security.png" width="48%" alt="Security tab">
  &nbsp;
  <img src="../screenshots/wifi.png" width="48%" alt="Wi-Fi heatmap">
</p>

## How it works

- `www/home.html` is one self-contained file: no frameworks, no CDN, no build step.
- `www/cgi-bin/home-status` is a POSIX shell CGI script (jshn, jsonfilter, curl) that answers the page with JSON. It caches API answers in `/tmp/home-cache`, so several open tabs don't hammer OPNsense.
- Background jobs run from cron every minute on the R7800: `inetctl.sh` (access control and bedtime warning), `netcheck.sh` (outage log), `tripwire.sh` and `attackmap.sh`.
- Everything the page changes is a validated JSON POST: same-origin only, a size limit, and the password where it matters.

## API keys

The page never sees a key. They live in `/etc/dashboard/secrets` on the R7800 (mode 600); see [`config/secrets.example`](../config/secrets.example).

**OPNsense, read-only user `dashboard`.** Privileges:

- Lobby: Dashboard
- Diagnostics: ARP Table (device list via `diagnostics/interface/get_arp`)
- the firewall log's Live View (attack map via `diagnostics/firewall/log`)
- whatever covers activity, gateways, traffic, interfaces and services in your version

A few things have no read-only privilege in 26.x (system info, DHCP leases, Unbound statistics). I left those out rather than give the key write access. That's why ad blocking is shown as a live test (a known ad domain looked up through OPNsense every 5 minutes) instead of a percentage.

**OPNsense, control user `dashctl`.** Alias edit and show/kill states, for access control only.

**Proxmox.** A user `dashboard@pve` with an API token, privilege separation off, and the role **PVEAuditor** on `/`.

`scripts/dash-probe.sh` and `scripts/ctl-probe.sh` test every API call the dashboard uses, and print the HTTP code for each. 403 means a missing privilege, or, in this OPNsense version, sometimes the camelCase name of an endpoint that only works in snake_case.

## Install

Create the keys first, and save them on the R7800 as `/etc/dashboard/secrets` in the format of [`config/secrets.example`](../config/secrets.example). Then, on the R7800:

```sh
cd /tmp
wget -O repo.tar.gz https://github.com/<user>/<repo>/archive/refs/heads/main.tar.gz
tar xzf repo.tar.gz && cd <repo>-main
sh scripts/install-dashboard.sh
```

The installer is safe to run again. It updates the files and keeps the keys, names, reminders, schedule and password. It also adds everything to `/etc/sysupgrade.conf`, so a firmware upgrade keeps it, and it ends with a self-test. The IoT Wi-Fi drops for a few seconds the first time, while the tripwire address is added.

Settings worth changing in `home.html`:

- the addresses in the `INFRA` and `APPS` tables,
- `HOME_LATLON`, your position for the attack map.

## The fun parts

**Attack map.** `attackmap.sh` reads the firewall log every minute and counts inbound IPv4 blocks on WAN once each (by the log entry's digest). It looks up the country locally, against DB-IP Lite: about 5 MB, downloaded monthly into RAM, never to flash. No addresses are sent anywhere. Raw lines are kept for two days in RAM, daily totals on flash.

**Tripwire.** The R7800 holds a decoy address on the IoT network (10.0.40.9). An nftables chain (`scripts/50-tripwire.nft`) logs and drops anything sent to it, and `tripwire.sh` turns those log lines into a push, at most once per source per hour. Test it from the home network: `ping 10.0.40.9`.

**Wi-Fi heatmap.** Upload a floor plan, then walk around with a phone on the home Wi-Fi and tap where you stand. The R7800 finds the phone by its IP (`/proc/net/arp`), reads its own signal for that station three times (`iw station get`), and stores the average. The browser interpolates between the points. Separate views for 5 and 2.4 GHz.

**Reminders and pushes.** `remind.sh` and `push.sh` post to a private ntfy topic created at install. Keep the messages general: anyone who knows the topic can read them.

## Security model

- Reachable from the home network, the tailnet and the cabin. IoT, Lab and guests are rejected by the R7800's firewall, and nothing is open to the internet.
- Reading is open to anyone who can reach the page. Changing anything needs the password.
- Tailscale and the cabin count as inside. Anyone on those networks can open the page and see the device list.

## Troubleshooting

| Symptom | Likely cause |
|---|---|
| Device list empty | The ARP privilege is missing, or the endpoint name is wrong (`get_arp`). Run `scripts/dash-probe.sh`. |
| Proxmox card grey, 401 in the probe | `PVE_TOKEN` must be `user@realm!tokenid=secret`, all in one value. |
| Tripwire "not armed" | `/etc/nftables.d/50-tripwire.nft` missing, or the firewall not reloaded: `service firewall reload`. |
| Attack map stays at 0 | Default-block logging is off (*Firewall → Settings → Advanced*), or the Live View privilege is missing. |
| Floor plan upload fails | The error text shows what the R7800 received (type, size, first bytes). |
