# Maintenance, monitoring and backups

## Update policy

I update by hand, one box at a time, with a backup first.

| Box | How | Watch out for |
|---|---|---|
| **OPNsense** | *System → Firmware → Status* | The house is offline while it restarts. Update before installing plugins. |
| **Proxmox** | *Updates → Refresh*, then *Upgrade* | A new kernel needs a restart, and that takes the router down too. |
| **R7800** | The Updates tab sorts packages into app, core and firmware | Never run a full `apk upgrade`. `kmod-*`, `kernel` and `base-files` only come with a new firmware image. |
| **Docker** | Dockge, per stack | Nothing in the lab affects the router. |

## Backups

- **Proxmox:** *Datacenter → Backup*. A nightly job for VM 100 (OPNsense) and CT 101 (Docker), snapshot mode, ZSTD, keep 7 daily and 4 weekly.
- **OPNsense:** *System → Configuration → Backups*. Download the config after every larger change. *History* on the same menu can undo a single change.
- **R7800:** LuCI, *System → Backup*. The archive includes the dashboard, its keys and the schedule.

Backups on the same SSD protect against mistakes, not against a dead SSD. Keep a copy somewhere else. All of them contain secrets, so never put them in a repository.

## Quick diagnostics

```sh
# Proxmox: are the ports up, and is OPNsense attached to both bridges?
ip -br link
qm config 100 | grep net
bridge link

# R7800: which VLAN is each port and Wi-Fi network in?
ubus call network.device status '{"name":"br-lan"}'
tcpdump -ni lan1 -e -c 5 vlan 40

# R7800: dashboard jobs
/root/inetctl.sh status
logread | grep -E 'inetctl|netcheck|attackmap|push|TRIPWIRE' | tail
```

From a Windows PC:

```
ping 10.0.20.1
ping 9.9.9.9
nslookup openwrt.org 10.0.20.1
```

If the first works and the second doesn't, look at the PC's gateway before you blame OPNsense. If only the third fails, it's DNS.
