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
| CPU | Ryzen 5 5500 (Zen 3) is the only verified CPU |
| Windows | 64-bit. Tested only on Windows 11 (build 22000) |
| Linux | Not yet |

## Install

1. Download and unzip the release.
2. Double-click `Install.cmd` and accept the administrator prompt.

The installer uses WinGet to install [PawnIO](https://pawnio.eu) 2.2.0 when PawnIO is missing. It verifies the checksum of the AMD module from [PawnIO.Modules](https://github.com/namazso/PawnIO.Modules) and checks your sensors before replacing the running copy. It disables the known COOLLEO-DIG startup task if that task is enabled. The uninstaller restores the task if the installer disabled it and leaves PawnIO installed for any other programs that use it.

Run it from the administrator account you use to sign in. Use the same account for upgrades and removal.

- `Install.cmd -Fahrenheit` selects Fahrenheit. Pass the option again on upgrades to keep using Fahrenheit.
- `Install.cmd -KeepVendorApp` keeps B40S Display in standby and removes its Windows Startup entry.
- To remove B40S Display, run `uninstall.ps1` in `C:\Program Files\B40SDisplay`.

## Before you install: online games

Reading Ryzen temperature and power needs a kernel driver (PawnIO). Some anti-cheat software has blocked it; [FACEIT is a reported case](https://github.com/Rem0o/FanControl.Releases/issues/4114). Check the games you play.

## Readings

Temperature is the CPU's `Tctl` and power is the whole processor package. On the tested CPU `Tctl` equals `Tdie`; some older Ryzen models add an offset to `Tctl`, and on those the figure would read high. The vendor app can pick other sensors, so its numbers may differ.

## Security

The sensor driver requires administrator rights. The Windows Startup entry asks an elevated scheduled task to run a fixed command. The installing account can run the task from its regular session. Administrators and Windows can manage the task. The executable and its dependencies rely on the standard `Program Files` protections. The monitor sends reports only to a device with the matching USB IDs and HID descriptor.

## Build

```powershell
winget install --id zig.zig -e
powershell -ExecutionPolicy Bypass -File .\build.ps1
```

See [how it works](docs/HOW_IT_WORKS.md) and the [display protocol](docs/PROTOCOL.md).

## Credits

- [coolleo-display-linux](https://github.com/NGK-999/coolleo-display-linux) independently documented the same report layout.
- [PawnIO](https://pawnio.eu) by namazso; register details as used by [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor).
