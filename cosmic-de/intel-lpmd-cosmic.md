# intel-lpmd with COSMIC

Installed: `intel-lpmd` 0.1.0-1. Service `intel_lpmd.service` is enabled and running. On this ThinkPad it loaded `/etc/intel_lpmd/intel_lpmd_config_F6_M170.xml` (Core Ultra 9 185H, family 6, model 170, 45 W). A one-line journal warning about `/proc/sys/kernel/sched_itmt_enabled` is harmless: this kernel has no ITMT switch, and the daemon still started.

COSMIC stays the power UI. lpmd does not replace the Power page, screen blank, suspend, or the lid rule.

## What each piece still does

| You do this | Who handles it |
|---|---|
| COSMIC Power mode: Performance, Balanced, Power Saver | power-profiles-daemon sets EPP and the firmware platform profile. lpmd reads that same profile and applies the matching line in the XML. |
| Screen off after 10 minutes, then lock | `cosmic-idle` |
| Suspend after 15 minutes on battery, 30 minutes on AC | `cosmic-idle` runs `systemctl suspend` |
| Close the lid | `/etc/udev/rules.d/71-lid-suspend.rules` runs `systemctl suspend` |
| Low-power CPU behavior while the machine is awake and idle | intel-lpmd, only when the active profile's default is not `-1` |

The panel is on **Balanced** right now. In the Meteor Lake file that profile is forced off, so lpmd is running and doing nothing to the CPUs.

## Sync with the COSMIC power mode

No extra watcher is required. The battery applet writes `ActiveProfile` on power-profiles-daemon (`org.freedesktop.UPower.PowerProfiles`). That same process also owns `net.hadess.PowerProfiles`, which is the name `intel_lpmd` 0.1.0 subscribes to. On each change it applies the matching `*Def`:

| UI profile string | XML key | lpmd mode |
|---|---|---|
| `performance` | `PerformanceDef` | `-1` off, `0` auto, `1` always on |
| `balanced` | `BalancedDef` | same |
| `power-saver` | `PowersaverDef` | same |

`sudo intel_lpmd_control ON|OFF|AUTO` only lasts until the next UI change or service restart. The XML is what the panel reapplies.

## The three COSMIC modes

Settings → Power and Battery → Power mode maps straight onto the XML:

| COSMIC power mode | XML key | This file |
|---|---|---|
| Performance | `PerformanceDef` | `-1` never enter low-power mode |
| Balanced | `BalancedDef` | `-1` never enter |
| Power Saver (the battery profile) | `PowersaverDef` | `-1` never enter |

Values:

- `-1` — stay out. power-profiles-daemon keeps EPP. This is the current setup for every COSMIC mode.
- `0` — auto. Enter and leave from workload hints.
- `1` — always on, even while you are working.

`Mode` in this package is `1`: cgroup v2 isolate. When low-power mode actually turns on, tasks are pinned to the two LP-E cores (CPUs 20 and 21, the ones with no L3, max 2500 MHz). The P-cores and E-cores stay online but isolated. `lp_mode_cpus` is empty, so the daemon picks those LP-E cores itself.

Workload states, applied only while a profile is in auto or always-on:

| Hint | EPP | EPB |
|---|---|---|
| Idle | 255 | 15 |
| Battery life | 178 | 6 |
| Sustained | 64 | 6 |
| Bursty | 64 | 4 |

On the way out, lpmd writes back the EPP that power-profiles-daemon had set for the COSMIC mode. The platform profile (`balanced`, `low-power`, `performance`) stays with power-profiles-daemon.

## Turn it on for Balanced

Balanced is the mode this session uses. Edit the Meteor Lake file, not the generic one:

```xml
<!-- /etc/intel_lpmd/intel_lpmd_config_F6_M170.xml -->
<BalancedDef>0</BalancedDef>
```

Leave Performance at `-1` if you want that COSMIC mode to keep every core available. Set `PowersaverDef` to `0` or `1` only if you want the Power Saver profile to park work on the LP-E cores too.

Then:

```sh
sudo systemctl restart intel_lpmd.service
```

Switching the COSMIC power mode re-reads the matching `*Def`. You do not have to restart the service for a panel change. You do have to restart it after an XML edit.

## Temporary control

These override the running daemon until the next profile change or restart. They need root.

```sh
sudo intel_lpmd_control AUTO   # follow workload hints
sudo intel_lpmd_control ON     # pin to LP-E cores now
sudo intel_lpmd_control OFF    # release the pin; COSMIC's EPP returns
```

`AUTO` and `ON` use Mode 1 from the config, so the desktop session is scheduled onto CPUs 20–21. Expect the UI to feel slower until you run `OFF` or switch COSMIC to a profile whose `*Def` is `-1`.

## Check that it is alive

```sh
systemctl status intel_lpmd.service
journalctl -u intel_lpmd.service -b
```

A healthy start looks like this:

```
Looking for config file /etc/intel_lpmd/intel_lpmd_config_F6_M170_T45.xml
Looking for config file /etc/intel_lpmd/intel_lpmd_config_F6_M170.xml
```

The `T45` file is optional (a 45 W SKU override). It is not shipped, so the model file is the one in use.

While a low-power state is active, `energy_performance_preference` moves off `balance_power` to a number from the table above. When the state ends it goes back to the word power-profiles-daemon uses (`balance_performance`, `balance_power`, or `power`).

## What not to add

Do not install TLP next to this. TLP would fight both power-profiles-daemon and lpmd over EPP, and COSMIC's Power mode would stop meaning one thing. thermald is already installed and exits on purpose on this ThinkPad; leave it alone.

Suspend, lid close, and screen blank keep working whether lpmd is in low-power mode or not. After resume, COSMIC's selected power mode is still the one power-profiles-daemon holds, and lpmd follows that mode's `*Def` again.
