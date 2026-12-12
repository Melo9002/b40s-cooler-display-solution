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
$stage = "$dir.new"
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

$changes = @()      # what has really happened, for the failure message
$swapping = $false  # true once the installed files are being replaced
$upgrade = Test-Path $exe
try {
    # The startup entry and the task belong to whoever runs this, so it has to be the person logged in.
    if ($ForUser -and $ForUser -ne $identity.User.Value) {
        throw "Windows asked for another account's password. Log in with an administrator account and run this again."
    }
    $source = @("$PSScriptRoot\b40s-display.exe", "$PSScriptRoot\build\b40s-display.exe") |
        Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $source) { throw 'b40s-display.exe not found. Run build.ps1 first.' }

    if (-not (Test-Path $pawnLib)) {
        'Installing the PawnIO driver...'
        winget install --id namazso.PawnIO -e --source winget --accept-source-agreements
        if (-not (Test-Path $pawnLib)) { throw 'PawnIO did not install. See https://pawnio.eu' }
        $changes += 'installed the PawnIO driver'
    }

    # Everything is prepared and tested next to the install, so a working copy stays untouched.
    Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force $stage | Out-Null
    Copy-Item $source "$stage\b40s-display.exe"
    Copy-Item "$PSScriptRoot\uninstall.ps1" $stage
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
        if ((Get-FileHash "$stage\AMDFamily17.bin" -Algorithm SHA256).Hash -ne $binSha256) { throw 'Module checksum mismatch.' }
    }

    'Checking the sensors (5 seconds, nothing is sent to the cooler)...'
    $report = Join-Path $stage 'check.txt'
    $check = Start-Process "$stage\b40s-display.exe" -ArgumentList '--check', "`"$report`"" -Wait -PassThru
    if (Test-Path $report) { Get-Content $report }
    if ($check.ExitCode) { throw "Sensor check failed (code $($check.ExitCode))." }
    if ((Test-Path $report) -and (Get-Content $report) -contains 'display: not found') {
        Write-Host 'Warning: no supported display (USB 1A2C:4D84) was found.' -ForegroundColor Yellow
    }

    $swapping = $true
    $wasRunning = [bool](Get-Process b40s-display -ErrorAction SilentlyContinue | Where-Object Path -eq $exe)
    Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
    Get-Process b40s-display -ErrorAction SilentlyContinue | Where-Object Path -eq $exe | Stop-Process -Force
    Start-Sleep -Milliseconds 500
    New-Item -ItemType Directory -Force $dir | Out-Null
    if ($upgrade) {
        New-Item -ItemType Directory -Force "$stage\previous" | Out-Null
        foreach ($file in 'b40s-display.exe', 'uninstall.ps1', 'settings.ini', 'AMDFamily17.bin') {
            if (Test-Path "$dir\$file") { Copy-Item "$dir\$file" "$stage\previous" }
        }
    }
    foreach ($file in 'b40s-display.exe', 'uninstall.ps1', 'settings.ini', 'AMDFamily17.bin', 'check.txt') {
        if (Test-Path "$stage\$file") { Copy-Item "$stage\$file" $dir -Force }
    }
    $changes += "copied files to $dir"

    $action = New-ScheduledTaskAction -Execute $exe
    $principal = New-ScheduledTaskPrincipal -UserId $identity.Name -LogonType Interactive -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
    Register-ScheduledTask -TaskName $name -Action $action -Principal $principal -Settings $settings -Force | Out-Null
    $changes += "registered the scheduled task '$name'"

    $marker = "$dir\vendor-task-disabled"
    $vendor = Get-ScheduledTask -TaskName $vendorTask -ErrorAction SilentlyContinue
    if ($KeepVendorApp) {
        # No startup entry, or both programs would drive the display at the next login.
        Remove-ItemProperty $runKey -Name $name -ErrorAction SilentlyContinue
        if ($vendor -and (Test-Path $marker)) {
            Enable-ScheduledTask -TaskName $vendorTask | Out-Null
            Remove-Item $marker
            "Turned '$vendorTask' back on."
        }
        "Installed, but not started and not set to start with Windows. Run the installer without -KeepVendorApp to switch over."
    } else {
        # This entry is what Task Manager's Startup tab shows and toggles.
        Set-ItemProperty $runKey -Name $name -Value "`"$exe`""
        $changes += 'added the startup entry'
        # Only undo later what we changed: leave a task the user had already disabled as it is.
        if ($vendor -and "$($vendor.State)" -ne 'Disabled') {
            Disable-ScheduledTask -TaskName $vendorTask | Out-Null
            Set-Content $marker ''
            $changes += "disabled '$vendorTask'"
            "Disabled '$vendorTask' (uninstall turns it back on)."
        }
        Get-Process DeviceDriver -ErrorAction SilentlyContinue | Where-Object Path -like '*\COOLLEO-DIG\*' | Stop-Process -Force
        Start-ScheduledTask -TaskName $name
        "Installed and running. It will start with Windows."
    }
} catch {
    Write-Host "Install failed: $_" -ForegroundColor Red
    if ($swapping -and $upgrade) {
        try {
            Copy-Item "$stage\previous\*" $dir -Force
            if ($wasRunning) { Start-ScheduledTask -TaskName $name }
            Write-Host 'Your previous version was put back.'
        } catch {
            Write-Host "Could not put the previous version back: $_" -ForegroundColor Red
        }
    }
    if ($changes) { Write-Host "Changes made before the failure: $($changes -join '; '). uninstall.ps1 in $dir reverses ours." }
    else { Write-Host 'Nothing was changed.' }
} finally {
    Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue
}
Read-Host 'Press Enter to close'
