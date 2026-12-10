# Emergency-Unlock.ps1 - stops Lock In and puts your taskbar, icons and wallpaper back.
# Use it if Lock In ever gets stuck. While locked (the Windows key is blocked): press Ctrl+Shift+Esc for
# Task Manager, choose "Run new task", and run "Emergency Unlock.exe" (or this file) from the Lock In folder.
. (Join-Path $PSScriptRoot 'LockIn.Core.ps1')

Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe' OR Name = 'pwsh.exe' OR Name = 'Lock In.exe'" |
    Where-Object { $_.ProcessId -ne $PID -and ($_.Name -eq 'Lock In.exe' -or $_.CommandLine -like '*LockIn.ps1*') } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

Restore-LockInLook
Set-ShellHidden $false
