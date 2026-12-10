# Setup.ps1 - installs Lock In for the current user (no admin needed).
#   Copies Lock In to %LOCALAPPDATA%\Programs\LockIn, unblocks the files, and adds
#   Desktop + Start menu shortcuts. Running it again updates Lock In and keeps your settings.
param([string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'Programs\LockIn'),
      [string]$DesktopDir = [Environment]::GetFolderPath('Desktop'),
      [string]$StartMenuDir = (Join-Path ([Environment]::GetFolderPath('Programs')) 'Lock In'),
      [switch]$Quiet, [switch]$NoLaunch)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
function Say($text, $icon = 'Information') { if (-not $Quiet) { [void][System.Windows.Forms.MessageBox]::Show($text, 'Lock In setup', 'OK', $icon) } else { Write-Output $text } }

$src = Split-Path $PSScriptRoot -Parent          # the folder with Lock In.exe and app\
try {
    if (-not (Test-Path (Join-Path $src 'app\LockIn.ps1'))) { throw "Lock In's files aren't next to this setup. Unzip the whole folder first, then run Install Lock In again." }
    if (Test-Path (Join-Path $InstallDir 'app\data\state.json')) { throw 'Lock In is locked in right now. Unlock first, then run setup again.' }

    # Close a running copy (not locked, checked above) so its files can be replaced.
    Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" |
        Where-Object { $_.CommandLine -like "*$InstallDir*" -and $_.ProcessId -ne $PID } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

    New-Item -ItemType Directory -Force (Join-Path $InstallDir 'app') | Out-Null
    $same = (Resolve-Path $src).Path.TrimEnd('\') -eq (Resolve-Path $InstallDir).Path.TrimEnd('\')
    if (-not $same) {
        Get-ChildItem $src -File | Copy-Item -Destination $InstallDir -Force
        Get-ChildItem (Join-Path $src 'app') -File | Copy-Item -Destination (Join-Path $InstallDir 'app') -Force   # app\data (your settings) is left alone
    }
    # Files from a download are marked "from the internet"; clear that so Windows runs them quietly.
    Get-ChildItem $InstallDir -Recurse -File | Unblock-File

    $sh = New-Object -ComObject WScript.Shell
    function New-Shortcut($path, $target, $desc, $arguments = '') {
        $l = $sh.CreateShortcut($path); $l.TargetPath = $target; $l.Arguments = $arguments
        $l.WorkingDirectory = $InstallDir; $l.Description = $desc
        $l.IconLocation = "$(Join-Path $InstallDir 'app\lockin.ico'),0"; $l.Save()
    }
    # Shortcuts start PowerShell with no window at all (conhost --headless), so Windows Terminal
    # never opens a window for Lock In to close. (A small .exe launcher was tried: antivirus
    # holds programs that start hidden PowerShell, so shortcuts are used instead.)
    $conhost = Join-Path $env:WINDIR 'System32\conhost.exe'
    function Get-RunArgs($script) { "--headless powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File `"$(Join-Path $InstallDir "app\$script")`"" }
    New-Item -ItemType Directory -Force $StartMenuDir | Out-Null
    $desc = 'Lock in: only your chosen apps until you unlock.'
    New-Shortcut (Join-Path $DesktopDir 'Lock In.lnk') $conhost $desc (Get-RunArgs 'LockIn.ps1')
    New-Shortcut (Join-Path $StartMenuDir 'Lock In.lnk') $conhost $desc (Get-RunArgs 'LockIn.ps1')
    New-Shortcut (Join-Path $InstallDir 'Lock In.lnk') $conhost $desc (Get-RunArgs 'LockIn.ps1')
    New-Shortcut (Join-Path $StartMenuDir 'Now Playing.lnk') $conhost 'Music widget on its own.' (Get-RunArgs 'NowPlaying.ps1')
    New-Shortcut (Join-Path $StartMenuDir 'Emergency Unlock.lnk') $conhost 'Unlocks and puts everything back if Lock In gets stuck.' (Get-RunArgs 'Emergency-Unlock.ps1')
    # Emergency Unlock as a .cmd too: Task Manager's "Run new task > Browse" can pick it.
    $cmd = "@echo off`r`n`"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe`" -NoProfile -ExecutionPolicy Bypass -File `"%~dp0app\Emergency-Unlock.ps1`"`r`n"
    [IO.File]::WriteAllText((Join-Path $InstallDir 'Emergency Unlock.cmd'), $cmd, [Text.Encoding]::ASCII)
    $ps = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    New-Shortcut (Join-Path $StartMenuDir 'Uninstall Lock In.lnk') $ps 'Removes Lock In.' "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$(Join-Path $InstallDir 'app\Uninstall.ps1')`""
    Say "Lock In is installed.`n`nOpen it from the 'Lock In' icon on your desktop.`n`nIf it ever gets stuck: Ctrl+Shift+Esc (Task Manager) > Run new task > Browse to`n$InstallDir`nand run 'Emergency Unlock.cmd'."
    if (-not $NoLaunch) { Start-Process $conhost (Get-RunArgs 'LockIn.ps1') }
}
catch {
    Say "Setup didn't finish:`n`n$($_.Exception.Message)" 'Warning'
    exit 1
}
