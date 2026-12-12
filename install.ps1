# Installs B40S Cooler Display. Use an administrator account.
#   -Fahrenheit      show the temperature in F
#   -KeepVendorApp   leave COOLLEO-DIG's startup task alone (ours is installed but not started)
param([switch]$Fahrenheit, [switch]$KeepVendorApp)
$ErrorActionPreference = 'Stop'

$name = 'B40S Cooler Display'
$vendorTask = 'COOLLEO-DIG StartupTask'
$dir = Join-Path $env:ProgramFiles 'B40SDisplay'
$exe = Join-Path $dir 'b40s-display.exe'
$moduleUrl = 'https://github.com/namazso/PawnIO.Modules/releases/download/0.2.12/release_0_2_12.zip'
$moduleSha256 = '09698897ce19b92f1043a2e322cfcf0b1fe823e0b576971b178a65244fb0af9d'

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole('Administrators')
if (-not $admin) {
    $list = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    if ($Fahrenheit) { $list += '-Fahrenheit' }
    if ($KeepVendorApp) { $list += '-KeepVendorApp' }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $list
    return
}

try {
    $source = @("$PSScriptRoot\b40s-display.exe", "$PSScriptRoot\build\b40s-display.exe") |
        Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $source) { throw 'b40s-display.exe not found. Run build.ps1 first.' }

    if (-not (Test-Path "$env:ProgramFiles\PawnIO\PawnIOLib.dll")) {
        'Installing the PawnIO driver...'
        winget install --id namazso.PawnIO -e --accept-source-agreements
        if (-not (Test-Path "$env:ProgramFiles\PawnIO\PawnIOLib.dll")) { throw 'PawnIO did not install. See https://pawnio.eu' }
    }

    Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
    Get-Process b40s-display -ErrorAction SilentlyContinue | Where-Object Path -eq $exe | Stop-Process -Force
    New-Item -ItemType Directory -Force $dir | Out-Null

    if (-not (Test-Path "$dir\AMDFamily17.bin")) {
        'Downloading the AMD sensor module from github.com/namazso/PawnIO.Modules...'
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $work = Join-Path $dir 'download'
        New-Item -ItemType Directory -Force $work | Out-Null
        Invoke-WebRequest -UseBasicParsing $moduleUrl -OutFile "$work\modules.zip"
        if ((Get-FileHash "$work\modules.zip" -Algorithm SHA256).Hash -ne $moduleSha256) { throw 'Module checksum mismatch.' }
        Expand-Archive "$work\modules.zip" -DestinationPath "$work\modules" -Force
        $module = Get-ChildItem "$work\modules" -Recurse -Filter AMDFamily17.bin | Select-Object -First 1
        Copy-Item $module.FullName "$dir\AMDFamily17.bin"
        Remove-Item $work -Recurse -Force
    }

    Start-Sleep -Milliseconds 500
    Copy-Item $source $exe -Force
    Copy-Item "$PSScriptRoot\uninstall.ps1" $dir -Force
    Set-Content "$dir\settings.ini" "[display]`r`nfahrenheit=$([int][bool]$Fahrenheit)" -Encoding ASCII

    'Checking the sensors (5 seconds, nothing is sent to the cooler)...'
    $report = Join-Path $dir 'check.txt'
    Remove-Item $report -ErrorAction SilentlyContinue
    $check = Start-Process $exe -ArgumentList '--check', "`"$report`"" -Wait -PassThru
    if (Test-Path $report) { Get-Content $report }
    if ($check.ExitCode) { throw "Sensor check failed (code $($check.ExitCode)). Your current setup is unchanged." }

    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $action = New-ScheduledTaskAction -Execute $exe
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
    Register-ScheduledTask -TaskName $name -Action $action -Principal $principal -Settings $settings -Force | Out-Null

    # This entry is what Task Manager's Startup tab shows and toggles.
    Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name $name -Value "`"$exe`""

    if ($KeepVendorApp) {
        "Installed. COOLLEO-DIG was left alone, so $name was not started. Run only one of them."
    } else {
        if (Get-ScheduledTask -TaskName $vendorTask -ErrorAction SilentlyContinue) {
            Disable-ScheduledTask -TaskName $vendorTask | Out-Null
            Set-Content "$dir\vendor-task-disabled" ''
            "Disabled '$vendorTask' (uninstall turns it back on)."
        }
        Get-Process DeviceDriver -ErrorAction SilentlyContinue | Where-Object Path -like '*\COOLLEO-DIG\*' | Stop-Process -Force
        Start-ScheduledTask -TaskName $name
        "Installed and running. It will start with Windows."
    }
} catch {
    Write-Host "Install failed: $_" -ForegroundColor Red
}
Read-Host 'Press Enter to close'
