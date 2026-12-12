# Builds, tests and packages the Windows release. Needs Zig: winget install --id zig.zig -e
$ErrorActionPreference = 'Stop'
$version = '0.1.0'
Set-Location $PSScriptRoot

$zig = (Get-Command zig -ErrorAction SilentlyContinue).Source
if (-not $zig) {
    $zig = Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\zig.zig*" -Recurse -Filter zig.exe -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
}
if (-not $zig) { throw 'Zig not found. Install it with: winget install --id zig.zig -e' }

function Invoke-Zig { & $zig @args; if ($LASTEXITCODE) { throw "zig failed: $args" } }

New-Item -ItemType Directory -Force build, dist | Out-Null
$target = @('-target', 'x86_64-windows-gnu')

foreach ($test in 'test_protocol', 'test_sensors') {
    Invoke-Zig cc @target -Wall -Wextra -Werror "tests\$test.c" -o "build\$test.exe"
    & ".\build\$test.exe"
    if ($LASTEXITCODE) { throw 'Tests failed.' }
}
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\test_installer.ps1
if ($LASTEXITCODE) { throw 'Installer tests failed.' }

Invoke-Zig rc -- src\windows\app.rc build\app.res
Invoke-Zig cc @target -Os -s -municode -Wall -Wextra src\windows\main.c build\app.res `
    -o build\b40s-display.exe '-Wl,--subsystem,windows' -lsetupapi -lhid -lshell32 -ladvapi32

$stage = "build\b40s-display-$version"
New-Item -ItemType Directory -Force $stage | Out-Null
Copy-Item build\b40s-display.exe, Install.cmd, install.ps1, uninstall.ps1, README.md, LICENSE -Destination $stage -Force
$zip = "dist\b40s-display-$version-windows-x64.zip"
Compress-Archive -Path "$stage\*" -DestinationPath $zip -Force
"Built $zip"
Get-FileHash $zip -Algorithm SHA256 | Select-Object -ExpandProperty Hash
