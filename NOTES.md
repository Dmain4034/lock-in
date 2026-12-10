# Lock In: developer notes

## Sharing with friends
- Build: `build\Build-Package.ps1` makes `dist\LockIn\` and `dist\LockIn.zip` (about 40 KB).
- The zip holds only program files. Your `data\` folder (stats, app list, logs, wallpaper backup) is never included.
- Friends unzip it and double-click **Install Lock In.cmd**. Setup:
  - copies Lock In to `%LOCALAPPDATA%\Programs\LockIn` (no admin needed),
  - clears the "downloaded from the internet" mark on the files,
  - adds Desktop and Start menu shortcuts (Lock In, Now Playing, Emergency Unlock, Uninstall),
  - opens Lock In. On first launch the app picker opens so they can choose their own apps.
- Running setup again updates Lock In and keeps their settings. It refuses to run while locked in.
- Uninstall: Start menu > Lock In > Uninstall Lock In.

### Why there's no Lock In.exe
I tried a small .exe launcher, and Norton froze it every time, even in an empty folder.
A program that starts hidden PowerShell with "-ExecutionPolicy Bypass" is exactly what malware
does, so antivirus holds it. Shortcuts that run the same command work fine (your own shortcuts
already do), so setup makes shortcuts instead.

## Bugs fixed on the night of 2026-12-08
- **Emergency Unlock could be killed by Lock In.** Run from Task Manager, it opens a command window,
  and the instant blocker closed that window, killing the unlock. Console windows are now left to
  the twice-a-second check, which spares them while an Emergency Unlock is running.
- **Wrong wallpaper after unlocking (some PCs).** If Windows recorded the wallpaper as its own copy
  (`TranscodedWallpaper`), Lock In overwrote that copy with the LOCK IN. image and then "restored"
  it. It now uses its saved backup in that case.
- **Old Windows 10:** if the console can't be hidden, Lock In no longer closes its own console
  (which would have closed Lock In).
- Emergency Unlock instructions said Win+R, but the Windows key is blocked while locked in.
  They now say Task Manager > Run new task.

## Tested
- Install from a zip marked as downloaded, plus update, refusal while locked, first launch
  (picker opens) and uninstall. All of this ran in a throwaway folder, not your real install.
- Emergency Unlock surviving the blocker, while ordinary command windows still get caught.
- A full 1-minute test-mode lock-in: lock, timer runs out, back to the home screen. No errors.
- All earlier tests (bar, drag, fades, Windows+D, Windows+Shift+S, focus outline) pass again.
- Not tested: a friend's real PC, and two monitors.

## Friends list idea (not built yet)
Each person picks a username, and the app shows who is locked in right now and for how long,
like Discord's online list.
- It needs a small online database everyone's app can reach, for example Supabase or Firebase,
  both free for this size. You'd make the account (I can't sign up for you).
- Plan: a `presence` table (`username`, `locked_since`, `last_seen`).
  - While locked in, the app updates `last_seen` every 30 s.
  - The home screen lists friends with a `last_seen` under a minute old.
- Things to decide first: friend codes or one shared list, and whether usernames need a password.
