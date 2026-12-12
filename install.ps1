# Installs or upgrades B40S Cooler Display. Use an administrator account.
#   -Fahrenheit      show the temperature in F
#   -KeepVendorApp   leave COOLLEO-DIG in charge (ours is installed but does not start)
param([switch]$Fahrenheit, [switch]$KeepVendorApp, [string]$ForUser)
$ErrorActionPreference = 'Stop'

$name = 'B40S Cooler Display'
$vendorTask = 'COOLLEO-DIG StartupTask'
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$programFiles = [Environment]::GetFolderPath('ProgramFiles')
$dir = Join-Path $programFiles 'B40SDisplay'
$exe = Join-Path $dir 'b40s-display.exe'
$stage = "$dir.new-$([guid]::NewGuid().ToString('N'))"
$backup = "$dir.previous"
$pawnLib = Join-Path $programFiles 'PawnIO\PawnIOLib.dll'
$moduleUrl = 'https://github.com/namazso/PawnIO.Modules/releases/download/0.2.12/release_0_2_12.zip'
$moduleSha256 = '09698897ce19b92f1043a2e322cfcf0b1fe823e0b576971b178a65244fb0af9d'
$binSha256 = 'dae74615761b78bdf064dfb3e136252ddcc6fc727d88f14738d0e5800d427a91'

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$admin = ([Security.Principal.WindowsPrincipal]$identity).IsInRole('Administrators')
if (-not $admin) {
    $list = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-ForUser', $identity.User.Value)
    if ($Fahrenheit) { $list += '-Fahrenheit' }
    if ($KeepVendorApp) { $list += '-KeepVendorApp' }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $list
    return
}

function Get-TaskRegistration {
    $scheduler = New-Object -ComObject 'Schedule.Service'
    $scheduler.Connect()
    $scheduler.GetFolder('\').GetTask($name)
}

$driverAttempted = $false
$stopped = $false
$movedOld = $false
$movedNew = $false
$createdTask = $false
$changedTaskSecurity = $false
$changedRun = $false
$changedVendor = $false
$vendorProcessStopped = $false
$complete = $false
$locked = $false
$mutex = $null
try {
    # The startup entry and the task belong to whoever runs this, so it has to be the person logged in.
    if ($ForUser -and $ForUser -ne $identity.User.Value) {
        throw "Windows asked for another account's password. Log in with an administrator account and run this again."
    }
    $mutex = [Threading.Mutex]::new($false, 'Global\B40SDisplayMaintenance')
    try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (-not $locked) { throw 'Another B40S Display install or uninstall is in progress.' }
    if (Test-Path -LiteralPath $backup) {
        throw "A previous upgrade left a backup at $backup. Review it before retrying."
    }

    $upgrade = Test-Path -LiteralPath $dir
    if ($upgrade) {
        if ((Get-Item -LiteralPath $dir -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "The installation folder is redirected: $dir"
        }
        if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw "Unexpected contents at $dir." }
        $ownerFile = Join-Path $dir 'owner.sid'
        if ((Test-Path -LiteralPath $ownerFile) -and (Get-Content -LiteralPath $ownerFile -Raw).Trim() -ne $identity.User.Value) {
            throw 'Run the installer from the Windows account that owns this installation.'
        }
    }
    $tasks = @(Get-ScheduledTask -TaskPath '\')
    $oldTask = $tasks | Where-Object TaskName -eq $name
    $vendor = $tasks | Where-Object TaskName -eq $vendorTask
    if ($oldTask) {
        $owner = $oldTask.Principal.UserId
        if ($owner -and $owner -notlike 'S-1-*') {
            $owner = ([Security.Principal.NTAccount]::new($owner)).Translate([Security.Principal.SecurityIdentifier]).Value
        }
        if ($owner -ne $identity.User.Value -or @($oldTask.Actions).Count -ne 1 -or
            $oldTask.Actions.Execute -ne $exe -or $oldTask.Actions.Arguments -or $oldTask.Triggers -or
            ($oldTask.Actions.WorkingDirectory -and $oldTask.Actions.WorkingDirectory -ne $dir) -or
            "$($oldTask.Principal.LogonType)" -ne 'Interactive' -or "$($oldTask.Principal.RunLevel)" -ne 'Highest') {
            throw "The existing task '$name' belongs to another account or has an unexpected definition."
        }
    }
    $vendorEnabled = $vendor -and $vendor.Settings.Enabled
    $oldRun = if (Test-Path -LiteralPath $runKey) { (Get-ItemProperty -LiteralPath $runKey).PSObject.Properties[$name] }
    $source = @("$PSScriptRoot\b40s-display.exe", "$PSScriptRoot\build\b40s-display.exe") |
        Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $source) { throw 'b40s-display.exe not found. Run build.ps1 first.' }

    if (-not (Test-Path $pawnLib)) {
        'Installing the PawnIO driver...'
        $driverAttempted = $true
        winget install --id namazso.PawnIO -e --source winget --version 2.2.0 --no-upgrade --accept-source-agreements
        if ($LASTEXITCODE -or -not (Test-Path $pawnLib)) { throw 'PawnIO installation did not complete. See https://pawnio.eu' }
    }
    foreach ($path in (Split-Path $pawnLib), $pawnLib) {
        if ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "The PawnIO dependency path is redirected: $path"
        }
    }

    # Everything is prepared and tested next to the install, so a working copy stays untouched.
    New-Item -ItemType Directory $stage | Out-Null
    Copy-Item $source "$stage\b40s-display.exe"
    Copy-Item "$PSScriptRoot\uninstall.ps1" $stage
    Set-Content "$stage\owner.sid" $identity.User.Value -Encoding ASCII
    Set-Content "$stage\settings.ini" "[display]`r`nfahrenheit=$([int][bool]$Fahrenheit)" -Encoding ASCII

    $installed = "$dir\AMDFamily17.bin"
    if ((Test-Path $installed) -and (Get-FileHash $installed -Algorithm SHA256).Hash -eq $binSha256) {
        Copy-Item $installed $stage
    } else {
        'Downloading the AMD sensor module from github.com/namazso/PawnIO.Modules...'
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $work = Join-Path $stage 'download'
        New-Item -ItemType Directory -Force $work | Out-Null
        Invoke-WebRequest -UseBasicParsing $moduleUrl -OutFile "$work\modules.zip"
        if ((Get-FileHash "$work\modules.zip" -Algorithm SHA256).Hash -ne $moduleSha256) { throw 'Module checksum mismatch.' }
        Expand-Archive "$work\modules.zip" -DestinationPath "$work\modules" -Force
        $module = Get-ChildItem "$work\modules" -Recurse -Filter AMDFamily17.bin | Select-Object -First 1
        Copy-Item $module.FullName "$stage\AMDFamily17.bin"
        Remove-Item $work -Recurse -Force
    }
    if ((Get-FileHash "$stage\AMDFamily17.bin" -Algorithm SHA256).Hash -ne $binSha256) { throw 'Module checksum mismatch.' }

    'Checking the sensors (5 seconds, nothing is sent to the cooler)...'
    $report = Join-Path $stage 'check.txt'
    $check = Start-Process "$stage\b40s-display.exe" -ArgumentList '--check' -RedirectStandardOutput $report -Wait -PassThru
    $readings = Get-Content -LiteralPath $report
    $readings
    if ($check.ExitCode) { throw "Sensor check failed (code $($check.ExitCode))." }
    if ($readings -contains 'display: not found') {
        Write-Host 'Warning: no supported display (USB 1A2C:4D84) was found.' -ForegroundColor Yellow
    }
    if ($readings -notcontains 'display: found' -and $readings -notcontains 'display: not found') {
        throw 'The sensor check did not return a display status.'
    }

    $marker = 'vendor-task-disabled'
    $restoreVendor = Test-Path -LiteralPath "$dir\$marker"
    $taskDisabled = $oldTask -and -not $oldTask.Settings.Enabled
    if (($restoreVendor -and (-not $KeepVendorApp -or -not $vendor)) -or
        (-not $KeepVendorApp -and -not $taskDisabled -and $vendorEnabled)) {
        Set-Content "$stage\$marker" ''
    }
    $processes = @(Get-Process b40s-display -ErrorAction SilentlyContinue | Where-Object Path -eq $exe)
    $wasRunning = "$($oldTask.State)" -in 'Running', 'Queued' -or $processes.Count -gt 0
    if ($wasRunning) {
        $stopped = $true
        if ($oldTask -and "$($oldTask.State)" -in 'Running', 'Queued') { Stop-ScheduledTask -TaskPath '\' -TaskName $name }
        foreach ($process in $processes) {
            if (-not $process.WaitForExit(500)) {
                $process.Kill()
                if (-not $process.WaitForExit(5000)) { throw 'The installed process did not stop.' }
            }
        }
    }
    if ($upgrade) {
        [IO.Directory]::Move($dir, $backup)
        $movedOld = $true
    }
    [IO.Directory]::Move($stage, $dir)
    $movedNew = $true

    if (-not $oldTask) {
        $action = New-ScheduledTaskAction -Execute $exe -WorkingDirectory $dir
        $principal = New-ScheduledTaskPrincipal -UserId $identity.User.Value -LogonType Interactive -RunLevel Highest
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
            -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
        Register-ScheduledTask -TaskPath '\' -TaskName $name -Action $action -Principal $principal -Settings $settings | Out-Null
        $createdTask = $true
    }
    # The filtered logon token must be able to run the task, but only admins may change it.
    $registration = Get-TaskRegistration
    $oldTaskSecurity = $registration.GetSecurityDescriptor(5) # Owner and DACL
    $descriptor = "O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;FRFX;;;$($identity.User.Value))"
    $registration.SetSecurityDescriptor($descriptor, 0x10) # Do not add a separate principal ACE
    $changedTaskSecurity = -not $createdTask

    if ($KeepVendorApp) {
        if ($oldRun) {
            Remove-ItemProperty -LiteralPath $runKey -Name $name
            $changedRun = $true
        }
        if ($vendor -and $restoreVendor -and -not $vendorEnabled) {
            Enable-ScheduledTask -TaskPath '\' -TaskName $vendorTask | Out-Null
            $changedVendor = $true
        }
        if (-not $vendor -and $restoreVendor) { Write-Warning "Could not find '$vendorTask' to restore it." }
        'Installed in standby. Its Startup entry is off.'
    } elseif ($taskDisabled) {
        'Installed. The existing B40S scheduled task is disabled. Startup settings were preserved.'
    } else {
        if ($vendorEnabled) {
            Disable-ScheduledTask -TaskPath '\' -TaskName $vendorTask | Out-Null
            $changedVendor = $true
        }
        if (-not (Test-Path -LiteralPath $runKey)) { New-Item -Path $runKey -Force | Out-Null }
        Set-ItemProperty -LiteralPath $runKey -Name $name -Value "`"$exe`""
        $changedRun = $true
        Get-Process DeviceDriver -ErrorAction SilentlyContinue | Where-Object Path -like '*\COOLLEO-DIG\*' | ForEach-Object {
            Stop-Process -InputObject $_ -Force
            $vendorProcessStopped = $true
        }
        Start-ScheduledTask -TaskPath '\' -TaskName $name
        'Installed. Asked Task Scheduler to start the display monitor.'
    }
    $complete = $true
} catch {
    Write-Host "Install failed: $_" -ForegroundColor Red
    $rollbackFailed = $false
    $rollback = @()
    if ($createdTask) { $rollback += { Unregister-ScheduledTask -TaskPath '\' -TaskName $name -Confirm:$false } }
    if ($changedTaskSecurity) { $rollback += { $registration.SetSecurityDescriptor($oldTaskSecurity, 0x10) } }
    if ($changedRun) {
        $rollback += {
            if ($oldRun) { Set-ItemProperty -LiteralPath $runKey -Name $name -Value $oldRun.Value }
            else { Remove-ItemProperty -LiteralPath $runKey -Name $name }
        }
    }
    if ($changedVendor) {
        $rollback += {
            if ($vendorEnabled) { Enable-ScheduledTask -TaskPath '\' -TaskName $vendorTask | Out-Null }
            else { Disable-ScheduledTask -TaskPath '\' -TaskName $vendorTask | Out-Null }
        }
    }
    foreach ($undo in $rollback) {
        try { & $undo } catch {
            $rollbackFailed = $true
            Write-Host "Could not restore registration or startup settings: $_" -ForegroundColor Red
        }
    }
    if ($movedNew -or $movedOld -or $stopped) {
        try {
            if ($movedNew) { [IO.Directory]::Move($dir, $stage) }
            if ($movedOld) { [IO.Directory]::Move($backup, $dir) }
            if ($stopped -and $oldTask) { Start-ScheduledTask -TaskPath '\' -TaskName $name }
        } catch {
            $rollbackFailed = $true
            Write-Host "Could not restore the previous installation: $_. If the previous files were moved, look in $backup." -ForegroundColor Red
        }
    }
    if ($vendorProcessStopped) { Write-Host 'The running COOLLEO-DIG process was stopped. Reopen it if you were using it.' }
    if ($driverAttempted) { Write-Host 'PawnIO installation was attempted. PawnIO is left in place if installed.' }
    if (-not $rollbackFailed) {
        if ($movedNew -or $movedOld -or $stopped) { Write-Host 'Rolled back the B40S Display installation changes.' }
        elseif (-not $driverAttempted) { Write-Host 'Nothing was changed.' }
    }
} finally {
    foreach ($folder in @($stage) + $(if ($complete -and $movedOld) { $backup })) {
        if ($folder -and (Test-Path -LiteralPath $folder)) {
            try { Remove-Item -LiteralPath $folder -Recurse -Force } catch { Write-Warning "Could not clean up $folder. $_" }
        }
    }
    if ($locked) { $mutex.ReleaseMutex() }
    if ($mutex) { $mutex.Dispose() }
}
Read-Host 'Press Enter to close'
if (-not $complete) { exit 1 }
