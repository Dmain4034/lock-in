# Build-Package.ps1 - builds Lock In.exe and the installer dist\LockIn-Setup.exe.
# Only program files go in: never your data\ folder (stats, app list, logs, wallpaper backup).
# Needs: Windows' built-in .NET Framework compiler, and Inno Setup 6 (winget install JRSoftware.InnoSetup).
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$dist = Join-Path $root 'dist'

# 1) Lock In.exe: runs the scripts inside itself with the PowerShell engine built into Windows.
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$sma = [PSObject].Assembly.Location
& $csc /nologo /target:winexe /optimize+ "/win32icon:$PSScriptRoot\lockin.ico" "/r:$sma" /r:System.Windows.Forms.dll /r:System.Core.dll "/out:$PSScriptRoot\Lock In.exe" "$PSScriptRoot\LockInApp.cs"
if ($LASTEXITCODE) { throw 'Lock In.exe build failed' }

# 2) Installer.
$iscc = @("$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe", "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe") |
    Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) { throw 'Inno Setup 6 not found. Install it with: winget install JRSoftware.InnoSetup' }
if (Test-Path $dist) { Remove-Item $dist -Recurse -Force }
& $iscc /Q "$PSScriptRoot\LockIn.iss"
if ($LASTEXITCODE) { throw 'installer build failed' }

$setup = Join-Path $dist 'LockIn-Setup.exe'
"installer: $setup ($([math]::Round((Get-Item $setup).Length / 1KB)) KB)"
