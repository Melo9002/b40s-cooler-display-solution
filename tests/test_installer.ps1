# Runs copies of install.ps1 and uninstall.ps1 against a temporary folder, with every
# command that would touch the system replaced by a fake. Needs no administrator rights.
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot
$root = Join-Path ([IO.Path]::GetTempPath()) "b40s-test-$PID"
$programFiles = Join-Path $root 'Program Files'
$dir = Join-Path $programFiles 'B40SDisplay'
$package = Join-Path $root 'package'
New-Item -ItemType Directory -Force $package | Out-Null
Set-Content "$root\fake-module" 'module'
$fakeHash = (Get-FileHash "$root\fake-module" -Algorithm SHA256).Hash

# Point a copy of a script at the temporary folder. Stops if a line it relies on has moved.
function Copy-Script($file, $replacements) {
    $text = Get-Content "$repo\$file" -Raw
    foreach ($pattern in $replacements.Keys) {
        if ($text -notmatch $pattern) { throw "$file no longer matches '$pattern'; update the test." }
        $text = [regex]::Replace($text, $pattern, $replacements[$pattern].Replace('$', '$$'))
    }
    Set-Content "$package\$file" $text
}
Copy-Script 'install.ps1' @{
    '(?m)^\$admin = .*$'        = '$admin = $true'
    '(?m)^\$programFiles = .*$' = "`$programFiles = '$programFiles'"
    '(?m)^\$binSha256 = .*$'    = "`$binSha256 = '$fakeHash'"
}
Copy-Script 'uninstall.ps1' @{
    '(?m)^\$admin = .*$' = '$admin = $true'
    '(?m)^\$dir = .*$'   = "`$dir = '$dir'"
}

# ---- fakes -----------------------------------------------------------------
function Value($list, $flag) { $i = [array]::IndexOf($list, $flag); if ($i -ge 0) { $list[$i + 1] } }
function Log($entry) { $global:calls += $entry }
function Start-ScheduledTask { Log "start $(Value $args '-TaskName')" }
function Stop-ScheduledTask { Log "stop $(Value $args '-TaskName')" }
function Enable-ScheduledTask { Log "enable $(Value $args '-TaskName')" }
function Disable-ScheduledTask { Log "disable $(Value $args '-TaskName')" }
function Unregister-ScheduledTask { Log "unregister $(Value $args '-TaskName')" }
function Register-ScheduledTask { if ($global:registerFails) { throw 'register failed' }; Log 'register' }
function Get-ScheduledTask { [pscustomobject]@{ State = $global:vendorState } }
function New-ScheduledTaskAction { 'action' }
function New-ScheduledTaskPrincipal { 'principal' }
function New-ScheduledTaskSettingsSet { 'settings' }
function Get-Process { if ($global:running) { [pscustomobject]@{ Path = "$dir\b40s-display.exe" } } }
function Stop-Process { }
function Start-Sleep { }
function Set-ItemProperty { Log 'run entry set' }
function Remove-ItemProperty { Log 'run entry removed' }
function Read-Host { }
function winget { Log 'winget' }
function Invoke-WebRequest { Log 'download'; Set-Content (Value $args '-OutFile') 'tampered' }
function Start-Process {
    Set-Content (Value $args '-ArgumentList')[1].Trim('"') 'temp=40 C  package power=10 W', 'display: found'
    [pscustomobject]@{ ExitCode = $global:checkExit }
}

# ---- scenarios -------------------------------------------------------------
$script:failures = 0
function Check($what, $condition) { if (-not $condition) { Write-Host "FAIL: $what"; $script:failures++ } }

function Reset($installed) {
    Remove-Item $programFiles -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force "$programFiles\PawnIO" | Out-Null
    Set-Content "$programFiles\PawnIO\PawnIOLib.dll" 'dll'
    Set-Content "$package\b40s-display.exe" 'new'
    if ($installed) {
        New-Item -ItemType Directory -Force $dir | Out-Null
        Set-Content "$dir\b40s-display.exe" 'old'
        Set-Content "$dir\settings.ini" 'old settings'
        Copy-Item "$root\fake-module" "$dir\AMDFamily17.bin"
    }
    $global:calls = @(); $global:checkExit = 0; $global:vendorState = 'Ready'; $global:registerFails = $false; $global:running = $installed
}
function Run($script, $arguments) { (& "$package\$script" @arguments *>&1 | Out-String) }
function Installed { "$(Get-Content "$dir\b40s-display.exe" -ErrorAction SilentlyContinue)" }

Reset $true
$out = Run 'install.ps1' @{}
Check 'upgrade installs the new program' ((Installed) -eq 'new')
Check 'upgrade starts it and sets the startup entry' ($calls -contains 'start B40S Cooler Display' -and $calls -contains 'run entry set')
Check 'vendor task disabled and remembered' ($calls -contains 'disable COOLLEO-DIG StartupTask' -and (Test-Path "$dir\vendor-task-disabled"))
Check 'matching module is reused' ($calls -notcontains 'download')
Check 'staging folder removed' (-not (Test-Path "$dir.new"))

Reset $true
$global:checkExit = 3
$out = Run 'install.ps1' @{}
Check 'failed sensor check keeps the old program' ((Installed) -eq 'old')
Check 'failed sensor check keeps the old settings' ("$(Get-Content "$dir\settings.ini")" -eq 'old settings')
Check 'failed sensor check stops and changes nothing' ($calls.Count -eq 0 -and $out -match 'Nothing was changed')
Check 'staging folder removed after failure' (-not (Test-Path "$dir.new"))

Reset $true
$global:registerFails = $true
$out = Run 'install.ps1' @{}
Check 'late failure restores the old program' ((Installed) -eq 'old' -and $calls -contains 'start B40S Cooler Display')
Check 'late failure leaves the vendor task alone' ($calls -notcontains 'disable COOLLEO-DIG StartupTask')

Reset $true
$global:registerFails = $true; $global:running = $false
$out = Run 'install.ps1' @{}
Check 'rollback does not start a copy that was not running' ($calls -notcontains 'start B40S Cooler Display')

Reset $false
$global:vendorState = 'Disabled'
$out = Run 'install.ps1' @{}
Check 'fresh install downloads nothing tampered' ($calls -contains 'download' -and $out -match 'checksum mismatch')
Check 'tampered module installs nothing' (-not (Test-Path $dir) -and $out -match 'Nothing was changed')

Reset $true
$global:vendorState = 'Disabled'
$out = Run 'install.ps1' @{}
Check 'already disabled vendor task is not claimed' (-not (Test-Path "$dir\vendor-task-disabled"))
$global:calls = @()
$out = Run 'uninstall.ps1' @{}
Check 'uninstall does not enable a task the user disabled' ($calls -notcontains 'enable COOLLEO-DIG StartupTask')
Check 'uninstall removes the folder' (-not (Test-Path $dir) -and $out -match 'Removed')

Reset $true
$out = Run 'install.ps1' @{}
$global:calls = @(); $global:vendorState = 'Disabled'
$out = Run 'install.ps1' @{}
Check 'reinstall remembers the vendor task' (Test-Path "$dir\vendor-task-disabled")
$global:calls = @()
$out = Run 'install.ps1' @{ KeepVendorApp = $true }
Check 'KeepVendorApp sets no startup entry' ($calls -notcontains 'run entry set' -and $calls -contains 'run entry removed')
Check 'KeepVendorApp does not start ours' ($calls -notcontains 'start B40S Cooler Display')
Check 'KeepVendorApp hands back to the vendor task' ($calls -contains 'enable COOLLEO-DIG StartupTask' -and -not (Test-Path "$dir\vendor-task-disabled"))

Reset $true
$out = Run 'install.ps1' @{ ForUser = 'S-1-5-21-0-0-0-1' }
Check 'another account: nothing changes' ((Installed) -eq 'old' -and $calls.Count -eq 0 -and $out -match 'Nothing was changed')
$out = Run 'uninstall.ps1' @{ ForUser = 'S-1-5-21-0-0-0-1' }
Check 'another account: nothing removed' ((Installed) -eq 'old' -and $calls.Count -eq 0)

Set-Location $repo
Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue
if ($script:failures) { "$($script:failures) installer test(s) failed"; exit 1 }
'installer tests passed'
