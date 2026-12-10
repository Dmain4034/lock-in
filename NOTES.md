# Lock In: developer notes

## Building and sharing
- Lock In is C# (WPF on .NET Framework 4.8, which every Windows 10/11 PC has). Source in `src\`:
  `Program.cs` (entry, modes), `MainWindow.cs` (home, picker, lock bar, lock/unlock, updates),
  `Core.cs` (apps, blocking, wallpaper, state, stats), `NowPlaying.cs` (music widget),
  `Guard.cs` / `DesktopGuard.cs` / `Native.cs` / `Glow.cs` (Windows hooks and drawing), `ui\*.xaml` (layouts).
- `build\Build-Package.ps1` compiles it with the C# compiler built into Windows (so: C# 5, no `?.`,
  no `$"..."`), then builds the installer `dist\LockIn-Setup.exe`. `-ExeOnly` builds just the exe.
- `Lock In.exe` arguments: `--now-playing`, `--emergency`, `-DryRun`, `-AutoLock -Minutes N`.
  A copy named `Emergency Unlock.exe` always runs the unlock.
- Your data lives in `%LOCALAPPDATA%\LockIn` (set `LOCKIN_DATA` to use another folder for tests).
  The first run moves allowed.json / stats.json over from the old PowerShell version's `app\data`.
- The installer (Inno Setup, `build\LockIn.iss`) puts Lock In in `%LOCALAPPDATA%\Programs\LockIn`
  and needs no admin. Start menu entries, optional desktop icon, and Windows' installed apps entry.
  Uninstalling unlocks first.
- The music widget reaches Windows' media controls through reflection, because the built-in
  compiler can't reference them directly.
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
1. Bump the version in src\Core.cs (AppVersion), src\Program.cs (AssemblyVersion / AssemblyFileVersion) and build\LockIn.iss (AppVersion).
2. Run build\Build-Package.ps1.
3. Publish a GitHub release tagged vX.Y.Z with dist\LockIn-Setup.exe attached.
   The FIRST line of the release notes is the "what's new" line shown in everyone's update bar: keep it short.
