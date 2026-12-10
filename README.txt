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
  1. Unzip the whole LockIn folder (right-click the zip > Extract All).
  2. Double-click "Install Lock In.cmd".
     If Windows asks whether to run it, choose Run / Run anyway.
     (Lock In isn't from a big company, so Windows doesn't recognise it yet.)
  3. Open "Lock In" from your desktop. The first time, pick which apps you want to keep.

  No admin needed. It installs to %LOCALAPPDATA%\Programs\LockIn.

UNLOCKING
  Click Unlock on the bar and type:  i am done locking in
  Or wait for the timer to run out.

IF IT EVER GETS STUCK
  1. Press Ctrl+Shift+Esc to open Task Manager.
  2. Click "Run new task" > "Browse...", go to %LOCALAPPDATA%\Programs\LockIn
     and pick "Emergency Unlock.cmd". Press OK.
  That closes Lock In and puts your taskbar, icons and wallpaper back.
  Restarting your PC also works: Lock In puts everything back the next time it opens.

ANTIVIRUS
  Lock In blocks keys and closes other apps' windows, which can look suspicious to
  antivirus software (Norton, for example). If it gets flagged, you can add an
  exception for the Lock In folder.

UNINSTALL
  Start menu > Lock In > Uninstall Lock In.
