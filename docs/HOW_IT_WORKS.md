# How it works

## The picture

```mermaid
flowchart TD
    subgraph login["When you log in"]
        run["Startup entry<br/>(normal rights, exits at once)"] -->|asks to run| task["Scheduled task<br/>(administrator)"]
    end
    task --> app["b40s-display.exe<br/>loops once a second"]
    app -->|"read two registers"| lib["PawnIO driver<br/>+ AMDFamily17 module"]
    lib --> cpu["Ryzen CPU<br/>temperature, energy counter"]
    app -->|"one 64-byte USB report"| cooler["Cooler display<br/>temperature, watts, bar"]
```

## Each second

1. **Temperature:** read the CPU's `Tctl` register.
2. **Power:** read the CPU's energy counter. Watts = energy used since the last reading / time passed.
3. **Bar:** temperature / 10, at most 10.
4. **Send:** put the digits into a 64-byte report ([protocol](PROTOCOL.md)) and send it over USB.

The monitor skips a report when a sensor read fails, when temperature falls outside 1–125 °C, or when calculated package power exceeds 500 W. Power needs two valid energy samples. A failed counter read clears the baseline. A gap of 30 seconds or more, or a gap long enough to make the counter delta ambiguous at plausible power, discards that interval. The cooler turns its display off when reports stop.

## Why there are two startup pieces

Reading the CPU needs administrator rights. Windows does not auto-start administrator programs from the Startup list, so:

- the **Startup entry** is what you see and can switch off in Task Manager
- the **scheduled task** (no trigger of its own) holds the administrator permission, so you are not prompted at every login.

Programs running under the installing account can request the task's fixed command. The task accepts no caller-supplied arguments. The installer's elevated `--check` diagnostic sends its results to standard output and skips HID writes.

## What has administrator or kernel access

| Component | Access | Who wrote it |
|---|---|---|
| `b40s-display.exe` | Administrator | This project, source in `src/` |
| PawnIO driver | Kernel | namazso |
| `AMDFamily17.bin` | Runs inside PawnIO | PawnIO.Modules; limits which registers can be touched |

The program only asks to read. It never writes to the CPU, never uses the network, and writes to USB only on a device with the right ID and descriptor.

## What the installer changes

| Change | Undone by `uninstall.ps1` |
|---|---|
| `C:\Program Files\B40SDisplay\` | Yes |
| Scheduled task `B40S Cooler Display` | Yes |
| Startup entry `B40S Cooler Display` (your account) | Yes |
| Disables an enabled `COOLLEO-DIG StartupTask` in the root task folder | Restored if the installer disabled it and the task still exists |
| PawnIO driver | No. `winget uninstall --id namazso.PawnIO` |

For a fresh dependency install, WinGet selects PawnIO 2.2.0 and verifies the installer hash from its package manifest. A compatible existing PawnIO installation is reused. The installer verifies the AMD module archive and the extracted module against fixed SHA-256 hashes. It checks the module hash when reusing the installed copy.

An upgrade stages and checks the replacement before stopping the current monitor. If a later step fails, it attempts to restore the files, task permissions and Startup settings. If Windows stops midway or restoration fails, `C:\Program Files\B40SDisplay.previous` can contain the old files. Keep that folder until you have verified which copy and startup settings are active. The installer and uninstaller pause when this backup is present.

## Stopping it

End **B40S Cooler Display** in Task Manager. To stop it starting with Windows, switch it off on the Startup tab.

If the process exits unexpectedly, you can start it again from your regular Windows session with `schtasks /run /tn "B40S Cooler Display"`. The forced-exit test on Windows 11 build 22000 did not trigger an automatic restart.
