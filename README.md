# b40s-display

A tiny, unofficial replacement for the COOLLEO-DIG software: it shows CPU temperature, power and the bar on a **B40S DIG** cooler's display.

- No window, no tray icon, no network access, no updater.
- Starts with Windows. Listed on Task Manager's **Startup** tab, where you can turn it off.
- Not affiliated with or endorsed by COOLLEO.

## Footprint

Measured on a Ryzen 5 5500 over one minute or more (driver memory not included in either column):

| | b40s-display | COOLLEO-DIG 1.0.1.7 |
|---|---|---|
| CPU, one core | too low to register | 1.3 % |
| Private memory | 5.3 MB | 31 MB |
| Working set | 1.7 MB | 46 MB |
| Threads | 1 | 18 |

## Supported hardware

| Part | Supported |
|---|---|
| Display | USB `1A2C:4D84` (tested on one B40S DIG V2) |
| CPU | Tested only on a Ryzen 5 5500 (Zen 3). Other Ryzen CPUs may work, untested. Intel is not supported |
| Windows | 64-bit. Tested only on Windows 11 (build 22000) |
| Linux | Not yet |

## Install

1. Download and unzip the release.
2. Double-click `Install.cmd` and accept the administrator prompt.

The installer adds the [PawnIO](https://pawnio.eu) driver if it is missing (using `winget`), downloads its AMD module from [PawnIO.Modules](https://github.com/namazso/PawnIO.Modules) with a checksum check, checks your sensors, then turns off COOLLEO-DIG's startup task so the two do not fight over the display. If the check fails on an upgrade, the version you already have stays as it is.

Run it from your own administrator account, not by typing another account's password.

Options: `Install.cmd -Fahrenheit`, and `Install.cmd -KeepVendorApp`, which installs without starting it and leaves COOLLEO-DIG in charge. To remove: run `uninstall.ps1` in `C:\Program Files\B40SDisplay`.

## Before you install: online games

Reading Ryzen temperature and power needs a kernel driver (PawnIO). Some anti-cheat software has blocked it; [FACEIT is a reported case](https://github.com/Rem0o/FanControl.Releases/issues/4114). Check the games you play.

## Readings

Temperature is the CPU's `Tctl` and power is the whole processor package. On the tested CPU `Tctl` equals `Tdie`; some older Ryzen models add an offset to `Tctl`, and on those the figure would read high. The vendor app can pick other sensors, so its numbers may differ.

## Security

The sensor driver requires administrator rights, so the program runs elevated from a scheduled task with no trigger of its own; the Startup entry only asks that task to run. The files live in `Program Files`, which normal programs cannot change. It writes only to a device whose ID and HID descriptor both match.

## Build

```powershell
winget install --id zig.zig -e
powershell -ExecutionPolicy Bypass -File .\build.ps1
```

See [how it works](docs/HOW_IT_WORKS.md) and the [display protocol](docs/PROTOCOL.md).

## Credits

- [coolleo-display-linux](https://github.com/NGK-999/coolleo-display-linux) independently documented the same report layout.
- [PawnIO](https://pawnio.eu) by namazso; register details as used by [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor).
