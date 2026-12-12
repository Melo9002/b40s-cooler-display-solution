# Removes B40S Cooler Display and restores the vendor startup task if the installer disabled it.
param([string]$ForUser)
$ErrorActionPreference = 'Stop'
$name = 'B40S Cooler Display'
$vendorTask = 'COOLLEO-DIG StartupTask'
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$dir = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'B40SDisplay'
$exe = Join-Path $dir 'b40s-display.exe'

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$admin = ([Security.Principal.WindowsPrincipal]$identity).IsInRole('Administrators')
if (-not $admin) {
    Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-ForUser', $identity.User.Value
    return
}

$locked = $false
$mutex = $null
$complete = $false
try {
    if ($ForUser -and $ForUser -ne $identity.User.Value) {
        throw "Windows asked for another account's password. Log in with the administrator account that installed it."
    }
    $mutex = [Threading.Mutex]::new($false, 'Global\B40SDisplayMaintenance')
    try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (-not $locked) { throw 'Another B40S Display install or uninstall is in progress.' }
    if (Test-Path -LiteralPath "$dir.previous") {
        throw "A previous upgrade left a backup at $dir.previous. Review it before uninstalling."
    }
    if ((Test-Path -LiteralPath $dir) -and
        ((Get-Item -LiteralPath $dir -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "The installation folder is redirected: $dir"
    }
    $ownerFile = Join-Path $dir 'owner.sid'
    if ((Test-Path -LiteralPath $ownerFile) -and (Get-Content -LiteralPath $ownerFile -Raw).Trim() -ne $identity.User.Value) {
        throw 'Run the uninstaller from the Windows account that owns this installation.'
    }
    $tasks = @(Get-ScheduledTask -TaskPath '\')
    $task = $tasks | Where-Object TaskName -eq $name
    if ($task) {
        $owner = $task.Principal.UserId
        if ($owner -and $owner -notlike 'S-1-*') {
            $owner = ([Security.Principal.NTAccount]::new($owner)).Translate([Security.Principal.SecurityIdentifier]).Value
        }
        if ($owner -ne $identity.User.Value -or @($task.Actions).Count -ne 1 -or $task.Actions.Execute -ne $exe) {
            throw "The existing task '$name' belongs to another account or has an unexpected action."
        }
    }
    if ((Test-Path -LiteralPath $runKey) -and (Get-ItemProperty -LiteralPath $runKey).PSObject.Properties[$name]) {
        Remove-ItemProperty -LiteralPath $runKey -Name $name
        'Removed the B40S Display Startup entry.'
    }
    if ($task) {
        if ("$($task.State)" -in 'Running', 'Queued') { Stop-ScheduledTask -TaskPath '\' -TaskName $name }
        Unregister-ScheduledTask -TaskPath '\' -TaskName $name -Confirm:$false
        'Removed the B40S Display scheduled task.'
    }
    foreach ($process in (Get-Process b40s-display -ErrorAction SilentlyContinue | Where-Object Path -eq $exe)) {
        if (-not $process.WaitForExit(500)) {
            $process.Kill()
            if (-not $process.WaitForExit(5000)) { throw 'The installed process did not stop.' }
        }
    }
    if (Test-Path -LiteralPath "$dir\vendor-task-disabled") {
        $vendor = $tasks | Where-Object TaskName -eq $vendorTask
        if (-not $vendor) { Write-Warning "Could not find '$vendorTask' to restore it." }
        elseif (-not $vendor.Settings.Enabled) {
            Enable-ScheduledTask -TaskPath '\' -TaskName $vendorTask | Out-Null
            'Turned the COOLLEO-DIG startup task back on.'
        }
    }
    Set-Location $env:SystemRoot
    if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
    'Removed B40S Display. PawnIO stays installed for other programs that may use it.'
    $complete = $true
} catch {
    Write-Host "Uninstall failed: $_. You can retry from the installing account." -ForegroundColor Red
} finally {
    if ($locked) { $mutex.ReleaseMutex() }
    if ($mutex) { $mutex.Dispose() }
}
Read-Host 'Press Enter to close'
if (-not $complete) { exit 1 }
