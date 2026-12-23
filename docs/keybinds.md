# Keyboard shortcuts

Every shortcut of the desktop. Most are the caelestia dots' own, from their `hypr/variables.lua` at the version `flake.lock` pins; a bump of the dots can change them. The ones this repo adds or changes are marked **(here)**, and live in `modules/home/hyprland.nix`'s `hypr-user.lua` and the modules named. Super is the Windows key.

To change one: `hl.unbind("SUPER + W")` and a new `hl.bind(...)` in `hypr-user.lua`, as the ones there do. `hyprctl binds` lists what's bound right now.

## The shell

| Keys | What it does |
|---|---|
| Super (tap) | The launcher |
| Super+K | Show all of the shell's panels at once |
| Super+N | The sidebar: notifications and quick settings |
| Ctrl+Alt+C | Clear the notifications |
| Super+L | Lock the screen |
| Super+Alt+L | Bring the lock screen back, if the shell died while locked |
| Ctrl+Alt+Delete | The session menu: log out, reboot, shut down |
| Super+Shift+L | Sleep. A laptop suspends; the desktop never sleeps ([machines.md](machines.md#laptops)), so there it does nothing |
| Ctrl+Super+Shift+R | Stop the shell |
| Ctrl+Super+Alt+R | Restart the shell |

## Apps

| Keys | What it does |
|---|---|
| Super+T | Terminal: kitty **(here**, instead of the dots' foot) |
| Super+W | Browser: Zen **(here**, `home/apps/zen.nix`; the dots' `firefox` isn't installed) |
| Super+C | Editor: VSCodium |
| Super+E | Files: Thunar |
| Ctrl+Alt+V | The volume mixer, pwvucontrol **(here**: the dots run it by a name that isn't on the PATH) |
| Ctrl+Shift+Escape | btop, in a floating scratchpad (in kitty **here**) |
| Super+S | The special workspace, a scratchpad for any window |
| Super+M | The music scratchpad. It only shows and hides it: the dots' Spotify isn't installed |
| Super+R | The to-do scratchpad |
| Super+D | Nothing **(here)**: it's the dots' chat scratchpad, which Vesktop is kept out of ([theming.md](theming.md)) |

## Windows

| Keys | What it does |
|---|---|
| Super+Q | Close the window |
| Super+F | Fullscreen |
| Super+Alt+F | Maximize, keeping the bar |
| Super+Alt+Space | Float the window, or tile it again |
| Super+P | Pin a floating window to every workspace |
| Super+Alt+\ | Picture-in-picture: float the window, move it aside and pin it |
| Ctrl+Super+\ | Centre a floating window |
| Ctrl+Super+Alt+\ | Back to the default floating size, centred |
| Super+arrows | Focus the window in that direction |
| Super+Shift+arrows | Move the window in that direction |
| Super+- / Super+= | Narrower / wider (also Super+Alt+Left / Right) |
| Super+Shift+- / Super+Shift+= | Shorter / taller (also Super+Alt+Up / Down) |
| Super+Z, or Super+left mouse button | Drag the window |
| Super+X, or Super+right mouse button | Resize the window |
| Alt+Tab / Shift+Alt+Tab | Next / previous window |
| Super+, | Make a group (tabs) of the window, or dissolve it |
| Super+U | Take the window out of its group |
| Super+Shift+, | Lock the group, so new windows don't join it |
| Ctrl+Alt+Tab / Ctrl+Shift+Alt+Tab | Next / previous window of the group |

## Workspaces

| Keys | What it does |
|---|---|
| Super+1…0 | Go to workspace 1…10 |
| Super+Alt+1…0 | Move the window there, and follow it |
| Super+Shift+1…0 | Move the window there, and stay |
| Ctrl+Super+1…0 | Go to that group of ten workspaces (Ctrl+Super+Alt+1…0 moves the window) |
| Super+scroll, Super+Page Up / Down, Ctrl+Super+Left / Right | Previous / next workspace |
| Super+Alt+scroll, Super+Alt+Page Up / Down, Ctrl+Super+Shift+Left / Right | Move the window to the previous / next workspace |
| Ctrl+Super+scroll | Previous / next group of ten |
| Super+Alt+S, or Ctrl+Super+Shift+Up | Move the window to the special workspace |
| Ctrl+Super+Shift+Down | Move it back out |

## Screenshots and recording

| Keys | What it does |
|---|---|
| Print | Freeze the screen, pick a region, annotate it in Drawing; saved to `~/Pictures/Screenshots` and copied **(here)** |
| Shift+Print | The whole screen, saved and copied at once **(here)** |
| Super+Shift+T | Text out of a region of the screen (OCR, Portuguese and English), to the clipboard **(here)** |
| Ctrl+Alt+R | Record the screen; again to stop |
| Super+Alt+R | Record the screen with sound |
| Super+Shift+Alt+R | Record a region |
| Super+Shift+C | Pick a colour off the screen, copied as hex **(here**: the dots run hyprpicker by a name that isn't on the PATH) |

The dots' own screenshot keys (Super+Shift+S, Super+Shift+Alt+S) are unbound here: theirs only keeps the file if "Save" is clicked on the notification.

## Clipboard, emoji, media

| Keys | What it does |
|---|---|
| Super+V | The clipboard's history; pick an entry to copy it again |
| Super+Alt+V | The same list, to delete an entry |
| Super+. | The emoji picker |
| Ctrl+Super+Space | Play / pause (and the keyboard's own media keys) |
| Ctrl+Super+= / Ctrl+Super+- | Next / previous track |
| Ctrl+Super+Backspace | Stop |
| Super+Shift+M | Mute |
| The volume and brightness keys | Volume in steps of 10%; brightness on a laptop |

The dots' Ctrl+Shift+Alt+V (type the newest clipboard entry) is unbound here: it needs ydotool's daemon, which isn't set up.

## Games

| Keys | What it does |
|---|---|
| Super+H | MangoHud's overlay on and off, in whatever game Steam started **(here**, `gaming/steam.nix`; [gaming.md](gaming.md)) |
| Super+Alt+A | Roblox anti-AFK on and off **(here**, `gaming/crossmacro.nix`; the desktop only) |

## Touchpad gestures (laptops)

| Gesture | What it does |
|---|---|
| Four fingers left / right | Previous / next workspace |
| Three fingers up or down | Show or hide the special workspace |
| Four fingers down | Suspend |

## The macro pad

Its twelve keys and two knobs have their own page: [macropad.md](macropad.md).
