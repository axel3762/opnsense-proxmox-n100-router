# Internet schedule and per-device control in OPNsense

Pause the internet for the home network on a schedule or with one button, and set single devices to **Always**, **Normal** or **Off**. The dashboard is only the remote control; the blocking happens in OPNsense, which sees all traffic from Wi-Fi and cables alike.

<p align="center"><img src="../screenshots/access.png" width="70%" alt="Access tab"></p>

## How it's enforced

Four aliases in OPNsense:

| Alias | Type | Content |
|---|---|---|
| `NetInfra` | Host(s) | Proxmox and the R7800 (always online) |
| `NetAlways` | MAC address | devices that ignore pauses |
| `NetOff` | MAC address | devices that never get internet |
| `NetPause` | Network(s) | the home subnet while paused, a placeholder otherwise |

And four rules at the very top of LAN:

| # | Action | Source | Destination |
|---|---|---|---|
| 1 | Pass | NetInfra | any |
| 2 | Pass | NetAlways | any |
| 3 | Block | NetOff | **not** PrivateNets |
| 4 | Block | NetPause | **not** PrivateNets |

IoT gets only rule 3, at its top. I chose not to pause IoT, so the TV and the plugs keep working at night.

The destination is inverted ("not PrivateNets"), so blocked devices lose only the internet. They can still reach the dashboard, OPNsense and each other, which means you can never lock yourself out.

OPNsense can refuse an empty alias, so empty lists hold placeholders: `02:00:00:00:00:00` for the MAC lists, `192.0.2.1/32` for `NetPause`.

## How the R7800 drives it

`scripts/inetctl.sh` runs from cron every minute. It works out the wanted state from three files in `/etc/dashboard/`:

- `schedule`: `on days from to`, e.g. `1 12345 22:30 07:00` (days 1 = Monday). Windows may cross midnight.
- `manual`: empty (follow the schedule), `off` (paused until turned on), or `on <epoch>` (turned on during a window, until that window ends).
- `modes`: `mac always|off`; a device that isn't listed is Normal.

It only calls the OPNsense API when something changed: `setItem` on the alias, then `reconfigure`. When a device loses internet, its open connections are killed with `kill_states`, so a running video stops right away instead of whenever it ends by itself.

If the R7800 is off, the schedule doesn't run. But then the Wi-Fi is off too, so in practice nothing is lost. After a reboot, the next cron run puts everything back in the right state.

## The control key

A second OPNsense user (`dashctl`) with only "Firewall: Alias: Edit" and "Diagnostics: Show States". Its key sits next to the read-only one in `/etc/dashboard/secrets`.

The honest trade-off: alias-edit can change *any* alias, including `PrivateNets`, which keeps IoT isolated. Whoever gets root on the R7800 could weaken that. The R7800 only accepts SSH keys from the home network, so I accept that risk.

## Password

All changes on the page need a password: the switch, the schedule, device modes, device names, reminders, and the heatmap plan.

- Stored on the R7800 as `salt sha256(salt+password)`, never in plain text.
- The page stays unlocked for 10 minutes in that browser tab, and the schedule editor is greyed out while locked.
- 5 wrong tries lock it for 15 minutes.

## Limits worth knowing

- **Off and Always are MAC based.** Someone who changes their MAC can get around Off, and someone who copies the MAC of an Always device can get around a pause.
- **Tailscale may be a way around a pause.** Traffic from a device that uses OPNsense as its exit node arrives from a `100.x` address, which `NetPause` doesn't cover. I haven't tested this one yet.
- **Phones need "private Wi-Fi address" turned off** for the home network, or they show up as a new device every so often.
- **Bedtime warning:** a push to the family ntfy topic N minutes before a scheduled pause, set next to the schedule.
