# Build-Package.ps1 - builds Lock In.exe (C#, from src\) and the installer dist\LockIn-Setup.exe.
#   -ExeOnly : just build build\Lock In.exe
# Needs: Windows' built-in .NET Framework C# compiler (every Windows 10/11 PC has it),
#        and for the installer Inno Setup 6 (winget install JRSoftware.InnoSetup).
param([switch]$ExeOnly)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$src  = Join-Path $root 'src'
$dist = Join-Path $root 'dist'
$out  = Join-Path $PSScriptRoot 'Lock In.exe'

# 1) Lock In.exe
$fw  = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
$wpf = Join-Path $fw 'WPF'
$refs = @(
    "$wpf\PresentationFramework.dll", "$wpf\PresentationCore.dll", "$wpf\WindowsBase.dll", "$fw\System.Xaml.dll",
    "$fw\System.Drawing.dll", "$fw\System.Windows.Forms.dll", "$fw\System.Web.Extensions.dll", "$fw\Microsoft.CSharp.dll",
    "$fw\System.Core.dll", "$fw\System.Management.dll", "$fw\System.Runtime.WindowsRuntime.dll", "$fw\System.Runtime.dll"
) | ForEach-Object { "/r:$_" }
# The screen layouts and the icon go inside the exe.
$resources = @(Get-ChildItem "$src\ui\*.xaml" | ForEach-Object { "/resource:$($_.FullName),$($_.Name)" }) + "/resource:$PSScriptRoot\lockin.ico,lockin.ico"
$files = Get-ChildItem "$src\*.cs" | ForEach-Object { $_.FullName }
& "$fw\csc.exe" /nologo /target:winexe /platform:anycpu /optimize+ /codepage:65001 /warn:0 "/win32icon:$PSScriptRoot\lockin.ico" `
    "/out:$out" $refs $resources $files
if ($LASTEXITCODE) { throw 'Lock In.exe build failed' }
"exe: $out ($([math]::Round((Get-Item $out).Length / 1KB)) KB)"
if ($ExeOnly) { return }

# 2) Installer.
$iscc = @("$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe", "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe") |
    Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) { throw 'Inno Setup 6 not found. Install it with: winget install JRSoftware.InnoSetup' }
if (Test-Path $dist) { Remove-Item $dist -Recurse -Force }
& $iscc /Q "$PSScriptRoot\LockIn.iss"
if ($LASTEXITCODE) { throw 'installer build failed' }

$setup = Join-Path $dist 'LockIn-Setup.exe'
"installer: $setup ($([math]::Round((Get-Item $setup).Length / 1KB)) KB)"
