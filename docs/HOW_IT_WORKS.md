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

If a reading fails or is implausible (0 °C or less, over 125 °C, over 500 W), nothing is sent. If the reports stop, the cooler turns its display off.

## Why there are two startup pieces

Reading the CPU needs administrator rights. Windows does not auto-start administrator programs from the Startup list, so:

- the **Startup entry** is what you see and can switch off in Task Manager;
- the **scheduled task** (no trigger of its own) holds the administrator permission, so you are not prompted at every login.

One side effect: any program running under your account can ask that task to start. All it can do is start this one program.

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
| Disables `COOLLEO-DIG StartupTask` | Yes, turned back on |
| PawnIO driver | No. `winget uninstall --id namazso.PawnIO` |

The installer downloads two things: PawnIO (through `winget`) and the module archive from GitHub (checked against a fixed SHA-256).

## Stopping it

End **B40S Cooler Display** in Task Manager. To stop it starting with Windows, switch it off on the Startup tab.
