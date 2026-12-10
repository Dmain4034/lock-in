# Build-Package.ps1 - builds dist\LockIn (the folder friends get) and dist\LockIn.zip.
# Only program files go in: never your data\ folder (stats, app list, logs, wallpaper backup).
$ErrorActionPreference = 'Stop'
$root  = Split-Path $PSScriptRoot -Parent
$dist  = Join-Path $root 'dist'
$pkg   = Join-Path $dist 'LockIn'

if (Test-Path $dist) { Remove-Item $dist -Recurse -Force }
New-Item -ItemType Directory -Force (Join-Path $pkg 'app') | Out-Null

# No .exe launcher: antivirus holds programs that start hidden PowerShell. Setup makes shortcuts instead.

foreach ($f in 'LockIn.ps1', 'LockIn.Core.ps1', 'NowPlaying.ps1', 'Emergency-Unlock.ps1', 'Setup.ps1', 'Uninstall.ps1') {
    Copy-Item (Join-Path $root $f) (Join-Path $pkg 'app')
}
Copy-Item "$PSScriptRoot\lockin.ico" (Join-Path $pkg 'app')
Copy-Item (Join-Path $root 'README.txt') $pkg

# Double-click installer.
$cmd = "@echo off`r`npowershell.exe -NoProfile -ExecutionPolicy Bypass -File `"%~dp0app\Setup.ps1`"`r`n"
[IO.File]::WriteAllText((Join-Path $pkg 'Install Lock In.cmd'), $cmd, [Text.Encoding]::ASCII)

$zip = Join-Path $dist 'LockIn.zip'
Compress-Archive -Path $pkg -DestinationPath $zip
Get-ChildItem $pkg -Recurse -File | ForEach-Object { $_.FullName.Substring($pkg.Length + 1) }
"zip: $zip ($([math]::Round((Get-Item $zip).Length / 1KB)) KB)"
