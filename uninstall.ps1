# Removes B40S Cooler Display and restores the vendor startup task if the installer disabled it.
$ErrorActionPreference = 'Stop'
$name = 'B40S Cooler Display'
$dir = Join-Path $env:ProgramFiles 'B40SDisplay'
$exe = Join-Path $dir 'b40s-display.exe'

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole('Administrators')
if (-not $admin) {
    Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`""
    return
}

try {
    Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
    Get-Process b40s-display -ErrorAction SilentlyContinue | Where-Object Path -eq $exe | Stop-Process -Force
    Unregister-ScheduledTask -TaskName $name -Confirm:$false -ErrorAction SilentlyContinue
    Remove-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name $name -ErrorAction SilentlyContinue
    if (Test-Path "$dir\vendor-task-disabled") {
        Enable-ScheduledTask -TaskName 'COOLLEO-DIG StartupTask' -ErrorAction SilentlyContinue | Out-Null
        'Turned the COOLLEO-DIG startup task back on.'
    }
    Start-Sleep -Milliseconds 500
    Set-Location $env:TEMP
    Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue
    'Removed. The PawnIO driver stays installed; remove it with: winget uninstall --id namazso.PawnIO'
} catch {
    Write-Host "Uninstall failed: $_" -ForegroundColor Red
}
Read-Host 'Press Enter to close'
