# Uninstall.ps1 - removes Lock In: unlocks if needed, deletes the shortcuts and the Lock In folder.
param([string]$DesktopDir = [Environment]::GetFolderPath('Desktop'),
      [string]$StartMenuDir = (Join-Path ([Environment]::GetFolderPath('Programs')) 'Lock In'),
      [switch]$Quiet)

Add-Type -AssemblyName System.Windows.Forms
$installDir = Split-Path $PSScriptRoot -Parent
if (-not $Quiet) {
    $ok = [System.Windows.Forms.MessageBox]::Show("Remove Lock In from this PC?`n`nYour Lock In stats and settings will be deleted too.", 'Uninstall Lock In', 'YesNo', 'Question')
    if ($ok -ne 'Yes') { exit }
}

# Stop it and put the taskbar / wallpaper back, just like Emergency Unlock.
try { & (Join-Path $PSScriptRoot 'Emergency-Unlock.ps1') } catch { }
Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" |
    Where-Object { ($_.CommandLine -like '*NowPlaying.ps1*' -or $_.CommandLine -like '*LockIn.ps1*') -and $_.CommandLine -like "*$installDir*" -and $_.ProcessId -ne $PID } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Milliseconds 500

# Only remove shortcuts that point at this copy of Lock In.
$sh = New-Object -ComObject WScript.Shell
$desk = Join-Path $DesktopDir 'Lock In.lnk'
if ((Test-Path $desk) -and $sh.CreateShortcut($desk).Arguments -like "*$installDir*") { Remove-Item $desk -Force }
if (Test-Path $StartMenuDir) { Remove-Item $StartMenuDir -Recurse -Force }
Remove-Item $installDir -Recurse -Force -ErrorAction SilentlyContinue

if (-not $Quiet) { [void][System.Windows.Forms.MessageBox]::Show('Lock In has been removed.', 'Uninstall Lock In') } else { 'removed' }
