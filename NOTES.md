# Lock In: developer notes

## Building and sharing
- `build\Build-Package.ps1` builds `build\Lock In.exe` and the installer `dist\LockIn-Setup.exe`.
- **Lock In.exe** (`build\LockInApp.cs`) runs the scripts inside itself, using the PowerShell
  engine that ships with Windows, so it never starts powershell.exe. Arguments:
  `--now-playing` and `--emergency`. A copy named `Emergency Unlock.exe` always runs the unlock.
- The installer (Inno Setup, `build\LockIn.iss`) puts Lock In in `%LOCALAPPDATA%\Programs\LockIn`
  and needs no admin. It adds Start menu entries, an optional desktop icon, and an entry in
  Windows' installed apps. Uninstalling unlocks first.
- To release: raise `AppVersion` in `LockIn.iss` and `AssemblyVersion` in `LockInApp.cs`, build,
  then `gh release create vX.Y.Z dist\LockIn-Setup.exe`.
- Why not launch PowerShell from a small exe? Norton froze that exe every time.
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

## Releasing an update
1. Bump the version in LockIn.Core.ps1 ($script:AppVersion), build\LockIn.iss (AppVersion) and build\LockInApp.cs (AssemblyVersion / AssemblyFileVersion).
2. Run build\Build-Package.ps1.
3. Publish a GitHub release tagged vX.Y.Z with dist\LockIn-Setup.exe attached.
   The FIRST line of the release notes is the "what's new" line shown in everyone's update bar: keep it short.
