# Runs copies of install.ps1 and uninstall.ps1 against a temporary folder, with every
# command that would touch the system replaced by a fake. Needs no administrator rights.
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot
$root = Join-Path ([IO.Path]::GetTempPath()) "b40s-test-$PID"
$programFiles = Join-Path $root 'Program Files'
$dir = Join-Path $programFiles 'B40SDisplay'
$package = Join-Path $root 'package'
$fakeRunKey = Join-Path $root 'run-key'
New-Item -ItemType Directory -Force $package | Out-Null
Set-Content "$root\fake-module" 'module'
Set-Content $fakeRunKey 'fake'
$fakeHash = (Get-FileHash "$root\fake-module" -Algorithm SHA256).Hash
Copy-Item "$root\fake-module" "$root\AMDFamily17.bin"
Compress-Archive "$root\AMDFamily17.bin" "$root\modules.zip"
$fakeZipHash = (Get-FileHash "$root\modules.zip" -Algorithm SHA256).Hash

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
    '(?m)^\$moduleSha256 = .*$' = "`$moduleSha256 = '$fakeZipHash'"
    '(?m)^\$runKey = .*$'      = "`$runKey = '$fakeRunKey'"
    '(?m)^    \$registration = Get-TaskRegistration\r?$' = '    $registration = $global:testRegistration'
    'B40SDisplayMaintenance'   = "B40SDisplayMaintenanceTest-$PID"
}
Copy-Script 'uninstall.ps1' @{
    '(?m)^\$admin = .*$' = '$admin = $true'
    '(?m)^\$dir = .*$'   = "`$dir = '$dir'"
    '(?m)^\$runKey = .*$' = "`$runKey = '$fakeRunKey'"
    'B40SDisplayMaintenance' = "B40SDisplayMaintenanceTest-$PID"
}

# ---- fakes -----------------------------------------------------------------
function Value($list, $flag) { $i = [array]::IndexOf($list, $flag); if ($i -ge 0) { $list[$i + 1] } }
function Log($entry) { $global:calls += $entry }
function Start-ScheduledTask {
    Log "start $(Value $args '-TaskName')"
    if ($global:startFails) { $global:startFails = $false; throw 'start failed' }
    $global:taskState = 'Running'
}
function Stop-ScheduledTask { Log "stop $(Value $args '-TaskName')"; $global:taskState = 'Ready' }
function Enable-ScheduledTask {
    if ($global:enableFails) { throw 'enable failed' }
    Log "enable $(Value $args '-TaskName')"; $global:vendorState = 'Ready'
}
function Disable-ScheduledTask { Log "disable $(Value $args '-TaskName')"; $global:vendorState = 'Disabled' }
function Unregister-ScheduledTask {
    Log "unregister $(Value $args '-TaskName')"
    $global:taskState = $null
}
function Register-ScheduledTask {
    if ($global:registerFails) { throw 'register failed' }
    $global:taskState = 'Ready'
    Log 'register'
}
function Get-ScheduledTask {
    if ($global:vendorState) {
        [pscustomobject]@{
            TaskName = 'COOLLEO-DIG StartupTask'; State = $global:vendorState
            Settings = [pscustomobject]@{ Enabled = $global:vendorState -ne 'Disabled' }
        }
    }
    if ($global:taskState) {
        [pscustomobject]@{
            TaskName = 'B40S Cooler Display'; State = $global:taskState
            Settings = [pscustomobject]@{ Enabled = $global:taskState -ne 'Disabled' }
            Principal = [pscustomobject]@{ UserId = $global:taskOwner; LogonType = 'Interactive'; RunLevel = 'Highest' }
            Actions = [pscustomobject]@{ Execute = "$dir\b40s-display.exe" }
        }
    }
}
function New-ScheduledTaskAction { 'action' }
function New-ScheduledTaskPrincipal { 'principal' }
function New-ScheduledTaskSettingsSet { 'settings' }
function Get-Process { }
function Get-ItemProperty {
    if ($null -ne $global:runValue) { [pscustomobject]@{ 'B40S Cooler Display' = $global:runValue } }
    else { [pscustomobject]@{} }
}
function Set-ItemProperty { $global:runValue = Value $args '-Value'; Log 'run entry set' }
function Remove-ItemProperty { $global:runValue = $null; Log 'run entry removed' }
function Read-Host { }
function winget { Log 'winget' }
function Invoke-WebRequest {
    Log 'download'
    $destination = Value $args '-OutFile'
    if ($global:validDownload) { Copy-Item "$root\modules.zip" $destination }
    else { Set-Content $destination 'tampered' }
}
function Start-Process {
    if ((Value $args '-ArgumentList') -ne '--check') { throw 'Unexpected diagnostic arguments' }
    Set-Content (Value $args '-RedirectStandardOutput') 'temp=40 C  package power=10 W', $global:displayStatus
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
    $global:calls = @()
    $global:checkExit = 0
    $global:displayStatus = 'display: found'
    $global:vendorState = 'Ready'
    $global:registerFails = $false
    $global:startFails = $false
    $global:enableFails = $false
    $global:validDownload = $false
    $global:taskOwner = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $global:taskState = if ($installed) { 'Running' }
    $global:runValue = if ($installed) { 'original run value' }
    $global:testRegistration = [pscustomobject]@{ Descriptor = 'old descriptor' }
    $global:testRegistration | Add-Member ScriptMethod GetSecurityDescriptor { $this.Descriptor }
    $global:testRegistration | Add-Member ScriptMethod SetSecurityDescriptor { $this.Descriptor = $args[0] }
}
function Run($script, $arguments) { (& "$package\$script" @arguments *>&1 | Out-String) }
function Installed { "$(Get-Content "$dir\b40s-display.exe" -ErrorAction SilentlyContinue)" }

Reset $true
$out = Run 'install.ps1' @{}
Check 'upgrade installs the new program' ((Installed) -eq 'new')
Check 'upgrade starts it and sets the startup entry' ($calls -contains 'start B40S Cooler Display' -and $calls -contains 'run entry set')
Check 'vendor task disabled and remembered' ($calls -contains 'disable COOLLEO-DIG StartupTask' -and (Test-Path "$dir\vendor-task-disabled"))
Check 'matching module is reused' ($calls -notcontains 'download')
Check 'staging folder and backup removed' (-not (Test-Path "$dir.new-*") -and -not (Test-Path "$dir.previous"))
Check 'upgrade keeps the task registration and grants only read and execute to the owner' (
    $calls -notcontains 'register' -and $global:testRegistration.Descriptor -match 'FRFX' -and
    $global:testRegistration.Descriptor -match 'O:BA')

Reset $true
$global:checkExit = 3
$out = Run 'install.ps1' @{}
Check 'failed sensor check keeps the old program' ((Installed) -eq 'old')
Check 'failed sensor check keeps the old settings' ("$(Get-Content "$dir\settings.ini")" -eq 'old settings')
Check 'failed sensor check stops and changes nothing' ($calls.Count -eq 0 -and $out -match 'Nothing was changed')
Check 'staging folder removed after failure' (-not (Test-Path "$dir.new-*"))

Reset $true
$global:displayStatus = 'display: not found'
$out = Run 'install.ps1' @{}
Check 'missing optional display warns but allows installation' ((Installed) -eq 'new' -and $out -match 'no supported display')

Reset $true
$global:displayStatus = 'missing status'
$out = Run 'install.ps1' @{}
Check 'invalid diagnostic output preserves the running installation' ((Installed) -eq 'old' -and $calls.Count -eq 0)

Reset $true
$global:startFails = $true
$out = Run 'install.ps1' @{}
Check 'late failure restores and restarts the old program' ((Installed) -eq 'old' -and $taskState -eq 'Running')
Check 'late failure restores startup and task permissions' ($runValue -eq 'original run value' -and $testRegistration.Descriptor -eq 'old descriptor')
Check 'late failure restores the vendor task without claiming ownership' (
    $vendorState -eq 'Ready' -and -not (Test-Path "$dir\vendor-task-disabled"))

Reset $true
$global:startFails = $true; $global:taskState = 'Ready'
$out = Run 'install.ps1' @{}
Check 'rollback does not start a copy that was not running' ($taskState -eq 'Ready')

Reset $false
$global:registerFails = $true
New-Item -ItemType Directory $dir | Out-Null
Copy-Item "$root\fake-module" "$dir\AMDFamily17.bin"
Set-Content "$dir\b40s-display.exe" 'old without task'
$out = Run 'install.ps1' @{}
Check 'registration failure restores files and does not invent an old task' (
    (Installed) -eq 'old without task' -and -not $taskState -and -not $runValue -and $vendorState -eq 'Ready')

Reset $false
$global:vendorState = 'Disabled'
$out = Run 'install.ps1' @{}
Check 'fresh install downloads nothing tampered' ($calls -contains 'download' -and $out -match 'checksum mismatch')
Check 'tampered module installs nothing' (-not (Test-Path $dir) -and $out -match 'Nothing was changed')

Reset $false
$global:validDownload = $true
$out = Run 'install.ps1' @{}
Check 'fresh install succeeds with a verified download' (
    (Installed) -eq 'new' -and $calls -contains 'register' -and $taskState -eq 'Running' -and $runValue)

Reset $false
$global:validDownload = $true
$global:startFails = $true
$out = Run 'install.ps1' @{}
Check 'failed fresh install removes its task, files and startup entry and restores vendor state' (
    -not (Test-Path $dir) -and -not $taskState -and -not $runValue -and $vendorState -eq 'Ready')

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
$global:calls = @()
$out = Run 'install.ps1' @{}
Check 'reinstall remembers the vendor task' (Test-Path "$dir\vendor-task-disabled")
$global:calls = @()
$out = Run 'install.ps1' @{ KeepVendorApp = $true }
Check 'KeepVendorApp sets no startup entry' ($calls -notcontains 'run entry set' -and $calls -contains 'run entry removed')
Check 'KeepVendorApp does not start ours' ($calls -notcontains 'start B40S Cooler Display')
Check 'KeepVendorApp hands back to the vendor task' ($calls -contains 'enable COOLLEO-DIG StartupTask' -and -not (Test-Path "$dir\vendor-task-disabled"))

Reset $true
$global:taskState = 'Disabled'
$out = Run 'install.ps1' @{}
Check 'an explicitly disabled app task leaves the vendor and startup settings alone' (
    (Installed) -eq 'new' -and $taskState -eq 'Disabled' -and $vendorState -eq 'Ready' -and $runValue -eq 'original run value')

Reset $true
$out = Run 'install.ps1' @{}
$global:enableFails = $true
$out = Run 'uninstall.ps1' @{}
Check 'uninstall keeps the vendor marker when restoration fails' (
    $out -match 'Uninstall failed' -and (Test-Path "$dir\vendor-task-disabled") -and -not $taskState -and -not $runValue)
$global:enableFails = $false
$out = Run 'uninstall.ps1' @{}
Check 'uninstall retries after a partial failure' (-not (Test-Path $dir) -and $vendorState -eq 'Ready')

Reset $true
$global:taskOwner = 'S-1-5-21-0-0-0-1'
$out = Run 'install.ps1' @{}
Check 'upgrade rejects an existing task belonging to another account' ((Installed) -eq 'old' -and $calls.Count -eq 0)
$out = Run 'uninstall.ps1' @{}
Check 'uninstall rejects an existing task belonging to another account' ((Installed) -eq 'old' -and $calls.Count -eq 0)

Reset $true
$out = Run 'install.ps1' @{ ForUser = 'S-1-5-21-0-0-0-1' }
Check 'another account: nothing changes' ((Installed) -eq 'old' -and $calls.Count -eq 0 -and $out -match 'Nothing was changed')
$out = Run 'uninstall.ps1' @{ ForUser = 'S-1-5-21-0-0-0-1' }
Check 'another account: nothing removed' ((Installed) -eq 'old' -and $calls.Count -eq 0)

Set-Location $repo
Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue
if ($script:failures) { "$($script:failures) installer test(s) failed"; exit 1 }
'installer tests passed'
