# Removes B40S Cooler Display and restores the vendor startup task if the installer disabled it.
param([string]$ForUser)
$ErrorActionPreference = 'Stop'
$name = 'B40S Cooler Display'
$vendorTask = 'COOLLEO-DIG StartupTask'
$dir = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'B40SDisplay'
$exe = Join-Path $dir 'b40s-display.exe'

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$admin = ([Security.Principal.WindowsPrincipal]$identity).IsInRole('Administrators')
if (-not $admin) {
    Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-ForUser', $identity.User.Value
    return
}

try {
    if ($ForUser -and $ForUser -ne $identity.User.Value) {
        throw "Windows asked for another account's password. Log in with the administrator account that installed it."
    }
    Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
    Get-Process b40s-display -ErrorAction SilentlyContinue | Where-Object Path -eq $exe | Stop-Process -Force
    if (Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $name -Confirm:$false
    }
    Remove-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name $name -ErrorAction SilentlyContinue
    if ((Test-Path "$dir\vendor-task-disabled") -and (Get-ScheduledTask -TaskName $vendorTask -ErrorAction SilentlyContinue)) {
        Enable-ScheduledTask -TaskName $vendorTask | Out-Null
        'Turned the COOLLEO-DIG startup task back on.'
    }
    Start-Sleep -Milliseconds 500
    Set-Location $env:TEMP
    Remove-Item "$dir.new" -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path $dir) { throw "Could not delete $dir. Close anything using it and delete it by hand." }
    'Removed. The PawnIO driver stays installed, other programs may use it. To remove it: winget uninstall --id namazso.PawnIO'
} catch {
    Write-Host "Uninstall failed: $_" -ForegroundColor Red
}
Read-Host 'Press Enter to close'
