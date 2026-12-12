# B40S Display hardening review

The `hardening` branch passed an in-place upgrade on the Ryzen 5 5500. The running monitor could be restarted on demand after a forced exit. Automatic crash recovery, cold login, hibernate and resume, and the HWiNFO comparison remain release checks.

## Findings

| Classification | Finding and evidence |
|---|---|
| Confirmed defect | The starting branch backed up selected files and restored them on failure, but left changes to the Startup entry, task registration and vendor-task state in place. Fresh installs had no rollback. The new installer stages a full directory, keeps the old directory through the cutover, and reverses the system settings it changed on a caught failure. |
| Confirmed defect | The live B40S task was running under the installing user's interactive token at highest privilege. Its action had a fixed executable and no arguments or triggers. Its ACL granted that user's SID read access, with execute absent. Windows documents an execute requirement for on-demand Task Scheduler calls. The candidate grants the installing user read and execute, with administrators and SYSTEM managing the task. The effect at cold login still needs verification. [Task security contexts](https://learn.microsoft.com/en-us/windows/win32/taskschd/security-contexts-for-running-tasks) |
| Confirmed limitation | On the test PC, Task Scheduler recorded exit code `-1` after the monitor was forcibly terminated and left the task Ready. It did not relaunch the process during an 85-second observation despite a one-minute retry setting. Starting it again from the regular Windows session succeeded. Microsoft's protocol specification describes those retries for task start failures. [RestartOnFailure specification](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-tsch/2ff4aa5a-7bc4-449f-bbb1-27475645867f) |
| Confirmed defect | Uninstall suppressed errors when removing the Startup entry. It could report success with stale startup state. The candidate reports failure, keeps the vendor marker through a failed restoration, and supports retry. |
| Confirmed defect | A positive Tctl value below 1 °C passed validation and became a displayed zero. A failed MSR read also left the previous power baseline active. The candidate checks the displayed temperature and primes the power counter again after a failed energy read. |
| Potential risk requiring verification | Normal launcher elevation already passes the original SID and rejects alternate administrator credentials. The candidate checks the existing task owner and records the installer's SID for later upgrades and removal. A direct elevated fresh install uses the account that launched it. Test both UAC paths on Windows before release. |
| Potential risk requiring verification | The live executable, INI, AMD module, uninstaller and PawnIO DLL inherited standard Program Files permissions. Ordinary users had read/execute access and the executable was owned by Administrators. The project relies on those protections. A PC with customized writable ACLs needs separate review. |
| Potential risk requiring verification | The live PawnIO 2.2.0 DLL had a valid namazso Authenticode signature. The candidate pins 2.2.0 for a missing dependency through WinGet's exact package ID, whose manifest includes the installer hash. An existing installation is reused and exercised by the sensor check. The signed DLL observed here is evidence about this PC, and the runtime does not verify a publisher signature on every launch. [PawnIO WinGet manifest](https://raw.githubusercontent.com/microsoft/winget-pkgs/master/manifests/n/namazso/PawnIO/2.2.0/namazso.PawnIO.installer.yaml) |
| Potential risk requiring verification | A plausible small energy-counter reset can be indistinguishable from a genuine delta. The candidate suppresses implausibly large deltas, gaps of at least 30 seconds, and intervals where the counter could have completed a full cycle at plausible power. Sleep, hibernation and monitoring-tool coexistence still need hardware trials. |
| Recommended improvement | The starting `--check <file>` path required elevation and could not be selected through the fixed task action. The diagnostic now uses inherited stdout, which removes the output-path argument, and the installer captures the output in its protected staging folder. [Task argument substitution](https://learn.microsoft.com/en-us/windows/win32/taskschd/registeredtask-run) |
| Recommended improvement | The hardware monitor now requires an actual VID/PID match in addition to the collection descriptor, and fails closed if it cannot create the machine-wide instance mutex. The existing HID send-failure path closes the handle and retries discovery while valid sensor readings are available. |
| Optional improvement | Splitting the driver access and HID writer would require another process and an IPC interface. The current fixed task, protected files and narrow diagnostic mode keep the architecture small. Revisit privilege separation if the privileged component gains more inputs or responsibilities. |
| Not applicable | The initial stop-before-validation issue, unconditional vendor-task re-enable and dual Startup entry with `-KeepVendorApp` were already addressed on the starting branch's normal paths. It also already checked the reused AMD module against its pinned hash and resolved the PawnIO DLL through HKLM and restricted DLL search flags. The installed module matched the pinned hash. PawnIO remains installed on rollback and uninstall for other consumers. |

The live install included a vendor-task marker. The read-only lookup could not find the task at the expected root path, so its current enabled state and restoration were unverified. The marker cannot certify a legacy install's original vendor state. Startup methods outside that known task are outside the installer's scope.

## Test results

**Automated.** The Windows x64 Zig build and package passed. Tests cover protocol layout and full report padding, digit bounds, Fahrenheit and bar behavior, temperature edges, energy wrap and reset, long and ambiguous sampling gaps, and invalid input. The PowerShell suite uses simulated tasks, registry state and downloads with real temporary files. It covers staging and hash failures, late failures during fresh install and upgrade, restoration of the prior task ACL and Startup value, vendor-state preservation, partial uninstall retry, and rejection of a different account. A standard-user diagnostic smoke test confirmed both diagnostic invocations were denied and the old output path was untouched. Windows Task Scheduler and the USB hardware were outside these checks.

**Hardware trial.** The Ryzen 5 5500 ran Windows 11 build 22000.3260 and PawnIO 2.2.0. The previous installation's saved diagnostic reported 47–48 °C and 10–15 W. The candidate's live upgrade reused PawnIO, identified the supported HID collection and reported five samples at 48–49 °C and 9–12 W. The installed executable matched the build hash. Task Scheduler started it, and a subsequent request from a medium-integrity session succeeded while leaving the same process running. Neither set of readings had simultaneous HWiNFO data. Windows reported hibernation available and no standby mode available.

| Resource | Previously reported B40S baseline | Previous installed copy, 120 s | Candidate, 120 s |
|---|---:|---:|---|
| CPU, one core | Below measurement resolution | No recorded CPU-time increase | No recorded CPU-time increase |
| Private memory | 5.3 MB | 5.49–5.52 MiB | 5.32–5.41 MiB |
| Working set | 1.7 MB | 5.10–6.84 MiB | 5.86–5.91 MiB |
| Threads | 1 | 2 initially, then 1 | 4 initially, then 1 |

Both live samples used cumulative process CPU time and sampled memory and threads every 10 seconds. Driver memory is excluded. The historical vendor baseline was 1.3% of one core, 31 MB private memory, 46 MB working set and 18 threads. These are observations from separate runs with different process ages.

## Release gates, in order

1. Confirm the Startup entry starts the task after a cold login. Exercise a fresh install, alternate-credential rejection and uninstall in a disposable Windows environment.
2. Decide whether on-demand recovery after a terminated process is sufficient for release. Test hibernate and resume and display discovery when absent and after reconnection. Power down fully before changing an internal USB connection. Include a running HWiNFO session during part of the test.
3. Compare CPU (Tctl/Tdie) and processor package power against HWiNFO across idle, steady load and both transitions. Use matching sample windows and compare ranges or averages. The display truncates values to integers and each package power value averages the preceding interval.
4. Repeat the process measurements after warm-up if comparing small differences in working set or CPU use. Keep the Ryzen 5 5500 and B40S DIG V2 as the verified hardware until there is evidence for more.

The installer can roll back caught errors. An interruption such as power loss can leave `B40SDisplay.previous` for manual recovery. A newly installed shared PawnIO driver can remain after a failed install. Retryable uninstall preserves the vendor marker when restoration fails, but cannot restore a missing vendor task.
