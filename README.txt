LOCK IN.
========
One button, and your PC only runs the apps you choose until you're done.

While you're locked in:
  - Every app you didn't choose gets closed, and anything you open is closed instantly.
  - Your taskbar and desktop icons are hidden, and the wallpaper becomes a black LOCK IN. screen.
  - A bar at the bottom shows your apps (click to open/minimize, drag to reorder),
    the timer, and a music widget for whatever's playing.
  - The Windows key is blocked. Windows+D and Windows+Shift+S (screenshot) still work.
  - Task Manager (Ctrl+Shift+Esc) always works.

INSTALL
  1. Download LockIn-Setup.exe and open it.
     If Windows says "Windows protected your PC", click "More info" > "Run anyway".
     (Lock In isn't from a big company, so Windows doesn't recognise it yet.)
  2. Click through the installer. No admin needed.
  3. Open Lock In. The first time, pick which apps you want to keep.

UNLOCKING
  Click Unlock on the bar and type:  i am done locking in
  Or wait for the timer to run out.

IF IT EVER GETS STUCK
  1. Press Ctrl+Shift+Esc to open Task Manager.
  2. Click "Run new task" > "Browse...", go to %LOCALAPPDATA%\Programs\LockIn
     and pick "Emergency Unlock.exe". Press OK.
  That closes Lock In and puts your taskbar, icons and wallpaper back.
  Restarting your PC also works: Lock In puts everything back the next time it opens.

ANTIVIRUS
  Lock In blocks keys and closes other apps' windows, which can look suspicious to
  antivirus software. If it gets flagged, add an exception for the Lock In folder.

UNINSTALL
  Windows Settings > Apps > Installed apps > Lock In > Uninstall.
