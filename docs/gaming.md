# Gaming

Modules: `modules/gaming/`. The Steam client's caelestia theme is covered in [theming.md](theming.md#steam-gamingsteamnix).

## GameMode (`steam.nix`)

- Every game Steam starts gets it, with nothing in its launch options. Steam doesn't ask GameMode for anything by itself, and Proton games never do, so a user service, `steam-gamemode`, does: Steam starts every game under a process of its own (`reaper`), and within a few seconds the service hands everything under it to GameMode. The install scripts Steam runs before a game's first launch are left alone. GameMode lets go when the game exits.
- To check, with a game running: `gamemoded -s` says "gamemode is active", and `journalctl --user -u steam-gamemode` lists the processes it registered.
- Anything outside Steam starts with `gamemoderun <command>`.
- The user is in the `gamemode` group: GameMode's changes made as root (the CPU governor, the kernel's split-lock setting) are only allowed without a password for that group. On a machine that just got this, it takes a logout to apply.

## ntsync (`steam.nix`)

- The kernel's `ntsync` module is loaded at boot: Windows' locks and events done by the kernel itself, which Proton uses by itself when `/dev/ntsync` exists (checked with Proton Experimental 11.0; an older Proton that doesn't know it stays on fsync). Nothing to set per game.
- To check: `ls /dev/ntsync`, and while a game runs, `ls -l /proc/$(pgrep -n wineserver)/fd | grep ntsync`.
- If a game misbehaves with it, `PROTON_NO_NTSYNC=1 %command%` in its launch options puts that game back on fsync.

## MangoHud (`steam.nix`)

An overlay over the game with the frame rate, the frame times and their graph, the GPU's and CPU's load and temperature, and the video memory and RAM in use.

- It's in every game Steam starts, hidden until you ask: **Super+H** shows it, and hides it again. Nothing to set per game. Steam has to have been started since this was deployed; in a game from before, Super+H says so in a notification, as it does with no game running.
- Super+H is a Hyprland bind, so the game doesn't see the key. It runs `mangohud-toggle`, which takes the `no_display` line out of `~/.config/MangoHud/MangoHud.conf` or puts it back; MangoHud reads that file again whenever it changes. Every login and deploy writes the file anew, hidden.
- MangoHud's own shortcuts are turned off: it reads keys without taking them, so they'd reach the game as well, and its defaults are Shift with F1 to F4 and F9 to F12.
- To keep it out of one game: `DISABLE_MANGOHUD=1 %command%` in that game's launch options.
- This way covers Vulkan, which is every Proton game. A native OpenGL game needs `mangohud %command%` in its launch options, and anything outside Steam starts with `mangohud <command>`; Super+H works on those too.
- What it shows is `mangohudConf` in `steam.nix`.

## Variable refresh rate (`home/hyprland.nix`)

- On for fullscreen windows, on screens that support it (FreeSync, G-Sync Compatible): the screen shows each frame when the game has it, so a game running below the screen's rate neither tears nor stutters the way it does waiting for VSync. A screen without it is left as it is, and the desktop keeps a fixed rate, since some screens flicker when theirs changes.
- In the game: VSync off, and a frame limit a little below the screen's rate.
- To check, with the game fullscreen: `hyprctl monitors | grep vrr` says `vrr: true`.
- To try another value without deploying: `hyprctl eval 'hl.config({ misc = { vrr = 0 } })'` (0 off, 1 always, 2 fullscreen only). `hyprctl keyword` doesn't work with the Lua config.

## The shell's game mode (`home/caelestia.nix`)

- The game mode toggle in the shell's utilities panel (or `caelestia shell gameMode toggle`) turns off what the desktop spends on looks: Hyprland's animations, blur, shadows, gaps and rounded corners, and it allows tearing. Here it also makes windows opaque (kitty's background too), removes the gaps around a window that's alone on its workspace, squares the frame around the screen (which upstream means to, and doesn't) and with it the panels that hang from it (the launcher, the dashboard, the bar's popouts), and turns off the shell's own animations: drawers, popouts and menus open and close at once, without the slight stretch the shell gives a panel that moves, and hides the power menu's and media player's GIFs. It also tells apps to cut theirs (GTK's animations setting, which apps take as a request for reduced motion): Zen does, live, and turns them back on when game mode goes off.
- Turning it off reloads Hyprland's config, which puts everything back.
- The shell doesn't remember it: after a deploy that restarts the bar, or a new login, it's off.
- On `hyena-lt-intel` all of this is on all the time (`lowMemory`, [machines.md](machines.md)): game mode is on from the start and can't be turned off. Its toggle isn't in the utilities panel, and `caelestia shell gameMode disable` or `toggle` leaves it on.

## The NVIDIA laptop (`system/gpu.nix`)

- On `hyena-lt-ryzen-nvidia`, everything already runs on the NVIDIA GPU (there's no integrated one): nothing to set per game. On a machine with NVIDIA next to integrated graphics, games run on the integrated GPU unless offloaded: set a Steam game's launch options to `nvidia-offload %command%` (GameMode comes by itself, above), and start anything else with `nvidia-offload <command>`. See [machines.md](machines.md#nvidia-hyena-lt-ryzen-nvidia).

## Heroic (`heroic.nix`)

Heroic Games Launcher: the Epic Games, GOG and Amazon Prime Gaming libraries, and any other Windows game added by hand (**Add Game**).

- The module installs the launcher only. Signing in to each store (**Log in**, in the sidebar) and installing games happen inside it.
- Windows games need a Wine or Proton build, and Heroic fetches its own: with none around, its first start downloads one by itself (the latest Proton-CachyOS, as of Heroic 2.22), and **Wine Manager** in the sidebar has the others, GE-Proton among them. They go in `~/.config/heroic/tools`, where ProtonPlus (below) puts Heroic's too. It also offers the builds in Steam's `compatibilitytools.d`; Valve's own Proton only with **Allow using Valve Proton builds to run games** on, in **Settings → Advanced**.
- Games go in `~/Games/Heroic`, and each one's Wine prefix, with its saves, under `~/Games/Heroic/Prefixes`. The backup keeps the prefixes and Heroic's settings and sign-ins (`~/.config/heroic`), and leaves out the games and the Wine/Proton builds ([backups.md](backups.md)).
- GameMode isn't on by itself here: `steam-gamemode` only knows the games Steam starts. Turn on **Use GameMode** once, in **Settings → Game Defaults → Other**, and every game installed after that gets it; a game already installed has the same switch in its own settings (the game's page).
- MangoHud is a switch in the same place (**Enable MangoHud**). It reads the same settings as in Steam's games, so the overlay starts hidden and **Super+H** shows it.
- Gamescope has its own tab in a game's settings.
- Without `steam.nix`, Heroic still works, but those GameMode and MangoHud switches have nothing behind them.
- Its colours are the caelestia scheme's, as of the last time it was started ([theming.md](theming.md#heroic-gamingheroicnix)).

## ProtonPlus (`protonplus.nix`)

The Proton and Wine builds from outside Valve (GE-Proton, Proton-CachyOS and others), downloaded and removed from one window, for Steam and for Heroic. It lists the launchers it finds, and what each one has installed.

- Steam's go in `~/.local/share/Steam/compatibilitytools.d`. Steam only reads that folder when it starts: restart it, then choose the build for a game (its **Properties → Compatibility**) or for every game (**Settings → Compatibility**).
- Heroic's go in `~/.config/heroic/tools`, the folder its own Wine Manager uses, so each shows what the other installed. Heroic lists the ones installed for Steam as well.
- None of them is part of the system: `deploy` and the weekly input bump don't update one, and a new GE-Proton is a download in ProtonPlus. Each version is a folder of its own, and a game set to one stays on it.
- The backup leaves them out ([backups.md](backups.md)): they download again.

## Minecraft Java Edition (`minecraft.nix`)

- `prismlauncher` installs the launcher only. Signing in with a Microsoft account and creating/configuring instances (vanilla or modded, version + mod loader) happen inside it on first use.
- Instance data (worlds, mods, settings) lives in `~/.local/share/PrismLauncher` — covered by backing up `/home`.

## Minecraft Bedrock Edition (`minecraft.nix`)

[bedrock-on-linux](https://github.com/Wyze3306/BedrockOnLinux) runs the real Windows GDK build of Bedrock under steam-run/Proton, with native Xbox sign-in — no Android layer, no custom linker, just Proton as for any other Windows game. It ships no game files, so setup is interactive:

1. Launch `bedrock-on-linux` from the app menu.
2. Sign into a Microsoft account that owns Minecraft — twice: once for the Store download, once for Xbox Live (Friends/Realms/Marketplace). Achievements show in-game but don't unlock (a limitation of the tool).
3. The first run downloads the game from Microsoft under that account.

- If something breaks later (a Windows-side update, a crash), `bedrock-on-linux repair` rebuilds the Proton environment without touching worlds. Try that before reinstalling.
- `bedrock-on-linux doctor` runs a diagnostic if setup or launch fails.
- Data (Proton prefix, game, worlds, Xbox sign-in) lives in `~/.local/share/bedrock-on-linux` — covered by backing up `/home`.

### What didn't work

Two options tried and dropped first, in case either is fixed upstream:
- **mcpelauncher-ui-qt** (reimplements Android's dynamic linker to run Bedrock's native libraries on Linux): every Bedrock version tested segfaulted. Its custom symbol resolver lacks libc symbols current Bedrock builds call (`pthread_sigmask` — present in glibc itself per `nm`/`readelf`, so the gap is in mcpelauncher's shim).
- **Waydroid** ([virtualisation.md](virtualisation.md#waydroid-waydroidnix)): the container runs fine, but Bedrock crashes instantly with SIGSEGV in `libpairipcore.so`, Mojang's anti-tamper library, which appears to refuse to run in Waydroid's userdebug/test-keys LineageOS build. Confirmed on a from-scratch reinstall (new UID, new package path, same crash). Matches the open upstream report [waydroid/waydroid#2143](https://github.com/waydroid/waydroid/issues/2143), on unrelated Intel hardware, so it isn't specific to this machine's AMD GPU.

## Roblox (`roblox.nix`)

- Sober installs from Flathub and updates daily and on every boot. Sign into Roblox inside Sober on first launch.
- Sober gets the PipeWire socket and `SDL_AUDIO_DRIVER=pipewire,alsa`, so its audio talks to PipeWire directly. Without them, the voice-chat mic chopped and cut out for other players while the same mic was clean in Discord. Override changes only apply to a freshly started Sober, so quit it completely and reopen it after a deploy. To check which path it uses, look for Sober in `wpctl status` or `pw-top` while voice chat is unmuted: a node named `sober` (or similar) is the PipeWire path, `ALSA plug-in [sober]` is the old ALSA/PulseAudio path.
- **The frame rate cap is 165 FPS** instead of Roblox's 60, as long as "Maximum Frame Rate" in Roblox's settings is on Default. Picking a rate there (60, 120, 144 or 240) still works and is kept; going back to Default gives 165 again. Shift+F5 in a game shows the FPS counter.
  - The number is `fpsCap` at the top of `modules/gaming/roblox.nix`.
  - Roblox only reads the cap when it starts, so a change to `fpsCap`, or going back to Default in the menu, shows after closing Roblox and opening it again. On a fresh install that means the second launch: the first one creates Roblox's settings file.
  - It works by rewriting `FramerateCap` in `~/.var/app/org.vinegarhq.Sober/data/sober/appData/GlobalBasicSettings_13.xml` whenever Roblox saves it with the default (`-1`): the `roblox-fps-cap` user path unit and service. `journalctl --user -u roblox-fps-cap` shows its runs. If the cap is back at 60 after a Roblox update, check that file still has a `FramerateCap` line.

## CrossMacro and Roblox anti-AFK (`crossmacro.nix`)

[CrossMacro](https://github.com/alper-han/CrossMacro) is a GUI macro recorder/player and autoclicker that works on Wayland: record mouse/keyboard input or build a macro in its editor, then replay it with loops, delays, global hotkeys or a schedule. Open it from the app launcher ("CrossMacro").

- **Log out and back in (or reboot) after the first deploy.** Input goes through `crossmacro.service`, a daemon only `crossmacro` group members can use, and the group only applies to new logins. `crossmacro doctor --verbose` shows what's working if input doesn't.
- Macros, settings, hotkeys and schedules made in the app are its own (in `~/.config/crossmacro`), not managed by Nix.
- Its default global hotkeys while it's open are F8 (record), F9 (play) and F10 (pause). F9 is also Roblox's developer console, so change them in its Settings if that gets in the way.
- Like any Wayland input tool, it sends input to whichever window is focused.

### Roblox anti-AFK

Roblox disconnects players after 20 minutes without input. **Super+Alt+A** (or "Roblox Anti-AFK" in the launcher) turns on a loop that presses Space (a jump) every 2 minutes; press it again to turn it off. A notification confirms each change.

- It only presses the key while Roblox is the focused window and the screen isn't locked, so it never types into another app. **Leave Roblox focused** when going AFK.
- The simulated key counts as activity, so the screen won't lock or turn off while it's running with Roblox focused. (A lock screen would take the keyboard away from Roblox.)
- It turns itself off when Roblox closes, or if CrossMacro can't send input (the notification says why; usually the log-out step above).
- The key and interval are `antiAfkKey`/`antiAfkInterval` at the top of `modules/gaming/crossmacro.nix`. Keep the interval under caelestia's 3-minute lock timeout.
- It runs as the `roblox-anti-afk` user service: `journalctl --user -u roblox-anti-afk` for its log.

## Razer Tartarus Pro / Input Remapper (`input-remapper.nix`)

[Input Remapper](https://github.com/sezanzeb/input-remapper) changes what each key of one specific device does, so the keypad can be remapped without touching the regular keyboard. Open it from the app launcher ("Input Remapper"). It asks for your password when it opens, to read the devices.

1. Pick **Razer Razer Tartarus Pro** in the device list and create a preset. Make one per game if they need different layouts.
2. Add a mapping, click **Record** and press the keypad key, then type what it should send: a key (`a`, `F13`), a combination (`Control_L + c`), a mouse button (`BTN_LEFT`) or a macro (e.g. `key(1).wait(50).key(2)`). The output field autocompletes names.
3. **Apply** to start using it, and turn on **Autoload** so it's applied at every login and whenever the keypad is plugged in.

- One preset per device is active at a time. Switch presets in the app.
- Keys without a mapping keep doing what they did while a preset is on. **Without any preset the keypad's keys do nothing** (the scroll wheel still works): the desktop is told to ignore the keypad's own key devices and only sees what Input Remapper sends for them. That's on purpose. When a preset is swapped the keypad is briefly nobody's, and a key pressed right then used to reach Hyprland as its factory key and stay "held" forever, which made that key dead on every keyboard (or, for the round button's factory Alt, broke every Super shortcut) until the keypad was replugged. If that ever shows up again, replug the keypad.
- Mapped keys still go through the keyboard layout, which is US international. A key mapped to `'`, `` ` ``, `"`, `~` or `^` is a dead key, the same as typing it on the keyboard.
- The keypad's usual layout is the **Default** preset: 01 Esc, 02–05 `1`–`4`, 06–10 Tab Q W E R, 11 Left Ctrl, 12–15 A S D F, 16 Left Shift, 17–19 Z X C, 20 Space, round button Super, D-pad arrows. The round button is a real Super key, so it works with the Hyprland shortcuts (round + 02 is Super+1).
- **In Roblox games, key 07 opens the emote wheel instead of sending `Q`.** The keypad switches preset by itself while Roblox is in a game, and goes back to its usual (autoload) one when you leave the game or close Roblox, a couple of seconds after either. On Roblox's home screen it's the usual one. It follows the game that's open, not the focused window, so the preset stays on while you're in another window. The game's own `Q` action isn't on the keypad while it's open.
  - Every game gets the **Roblox** preset: Default with key 07 sending `.`, Roblox's own emote wheel key.
  - Games with their own emote key get their own preset, listed in `input-remapper.nix` under `robloxPresets` by the game's universe id. **FLATS** uses **Flats**: Default with key 07 sending `G`. FLATS runs under two universe ids, and both are listed.
  - To give a game its own: make its preset in the app (copying Default's file under a new name is the quickest start), join the game once, and get its id with `grep -ao 'universeid:[0-9]*' ~/.var/app/org.vinegarhq.Sober/data/sober/sober_logs/latest.log | tail -1`. Add the id and the preset's name to `robloxPresets`, copy the preset into the repo (below), and deploy.
  - It works by following Sober's log (`input-remapper-roblox-presets` user service). `journalctl --user -u input-remapper-roblox-presets` shows every switch. If it stops switching after a Roblox update, the log lines it looks for changed; the module's comment names them.
- Presets live in `~/.config/input-remapper-2`. The ones kept in this repo, in `modules/gaming/input-remapper-presets/` (same folder layout as the app's `presets`), are copied there on deploy only if they aren't there yet, which covers a fresh install. Default is also set to autoload, unless another preset was already picked for the keypad.
- Changes made in the app stay on this machine until you copy the preset back into the repo, e.g. `cp ~/.config/input-remapper-2/presets/"Razer Razer Tartarus Pro"/Default.json ~/succubi-os/modules/gaming/input-remapper-presets/"Razer Razer Tartarus Pro"/`. New presets work the same way. A change made in the repo copy only reaches a machine that doesn't have that preset yet. To pick it up, delete the local copy and deploy.
- Each mapping records which half of the keypad its key comes from (01–20 are one input device, the round button and D-pad another), by a hash of that device. If some keys stop being remapped after a kernel update, the hashes changed. Record those keys again in the app, save, and copy the preset back into the repo.
- Lighting is in Polychromatic (below). The analog keys' actuation depth and the keypad's onboard profiles need Razer's own software, which isn't available here, so its keys are plain on/off keys.
- If a preset stops applying, for example after a rebuild that restarted the daemon, run "input-remapper-autoload" from the launcher. Logs: `journalctl -u input-remapper` for the daemon, `journalctl --user -u input-remapper-autoload` for the login step.

## Razer lighting / Polychromatic (`openrazer.nix`)

[Polychromatic](https://polychromatic.app) sets the lighting of Razer devices, through the [OpenRazer](https://openrazer.github.io) drivers. Open it from the app launcher ("Polychromatic"), pick the device, and choose an effect, colour and brightness.

- **Log out and back in (or reboot) after the first deploy.** The OpenRazer daemon only runs for members of the `openrazer` group, which only applies to new logins. Until then Polychromatic says the daemon isn't running.
- The daemon starts at login and puts back the last lighting set, also when the keypad is plugged back in. Its saved settings are in `~/.config/openrazer`, not managed by Nix.
- Of the two Razer devices here, only the Tartarus Pro shows up. The Viper V3 Pro SE mouse isn't supported by this OpenRazer version yet.
- The Ripple effect lights up the keys as you press them, so the daemon has to see the presses. It can't while an Input Remapper preset is active on the keypad, because Input Remapper takes over the keypad's input. The other effects aren't affected.
- Log: `journalctl --user -u openrazer-daemon`.

## Trainers (`trainers.nix`)

The `trainer` command runs Windows trainers (Cheat Happens, FLiNG, Cheat Engine, any standalone `.exe`) inside a Steam game's own Proton session. A trainer started any other way can't find the game, because it's in a separate Wine session.

1. In Steam, open the game's **Properties → General → Launch Options** and set them to `trainer %command%`. If you already have options there, put `trainer` first, e.g. `trainer mangohud %command%`.
2. Launch the game once. That creates its folder, `~/Games/Trainers/<game name as Steam shows it>/`.
3. Put the trainer's `.exe` in that folder (unzip it first if it came zipped). From the next launch on, the trainer starts with the game, and a notification confirms it.

- Only one `.exe` can be in the folder, or nothing starts and a notification says why. Keep extra files (READMEs, DLLs the trainer needs) next to it.
- `trainer run <exe>` starts a trainer by hand in the running game, still only for games launched with `trainer %command%`. Add the Steam app id after it if more than one is running. `trainer list` shows the running games it can reach.
- The trainer's output goes to `~/.local/state/trainer/<app id>.log`.
- Close the trainer when you quit the game. While it's open, Steam may still show the game as running.
- Only Proton games are supported; native Linux games don't run Wine for a trainer to join.
- WeMod/Wand isn't covered. It's a full app that needs .NET installed in every game's prefix, not a standalone trainer.

How it works: with `STEAM_COMPAT_LAUNCHER_SERVICE=proton` set (which `trainer %command%` does), Proton starts the game through a launcher service on the session bus, `com.steampowered.App<app id>`. The Steam Linux Runtime's `steam-runtime-launch-client --inside-app=<app id>` runs commands through that service in the game's Proton environment, with its prefix and its `wine`.

## VR headset / ALVR (`vr.nix`)

- Headset pairing — installing the ALVR client on the headset and connecting it to this PC — is done once per headset, outside Nix.
- SteamVR itself is installed and configured through Steam.

## VRChat avatars (`vrchat-avatars.nix`)

- Sign in to Unity Hub once with a Unity account (free) and let it activate the Personal licence. VRChat's SDK names the exact Unity version it needs; install that one through the Hub.
- ALCOM (or `vrc-get` in a terminal) creates the avatar project and adds VRChat's SDK to it. The VRChat sign-in is in the SDK's panel inside Unity, and uploading needs an account at the "New User" trust rank or above.
- `~/Documents/roblox-to-vrchat/r2v.sh <Roblox username>` (outside the repo) turns a Roblox avatar into a rigged FBX with textures, ready to import into such a project.

## Niflheim (`niflheim.nix`)

Niflheim (a Brazilian Ragnarok Online server) has a native Linux client since 24/11/2026. It isn't packaged here: it updates itself in its own folder, like on Windows. To install it, or repair it (rerunning resumes and only fetches what's missing or wrong):

```
curl -fsSLO https://niflheim.com.br/patches/novo-stable-linux/instalar.sh
nix shell nixpkgs#openssl -c bash instalar.sh      # into ~/Niflheim; needs OpenSSL 3, which isn't on the system
```

It checks the manifest's Ed25519 signature and every file's SHA-256, then adds a "Niflheim" menu entry that starts `~/Niflheim/NiflheimGuard` (their anti-cheat, which launches `Niflheim.x86_64`). The Guard is static; the game only links libc and loads everything else at runtime through nix-ld, which `niflheim.nix` gives the libraries it asks for.

The files match the Windows client's (same GRFs), so a Windows install can seed it: copy the identical files in with `cp --reflink=always` before running the script, and it downloads only the Linux-specific ~300 MB.

The same client also plays on the private server ([Private Ragnarok](https://github.com/hellenast/niflheim-ragnarok), "Client setup").

