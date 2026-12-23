# Soundboard (`desktop/soundpad.nix`)

[PipeWire Soundpad](https://github.com/arabianq/pipewire-soundpad) (PWSP) plays sound files into a virtual microphone of its own, **PWSP Virtual Mic**, and on the speakers at the same time. It runs on Linux itself and has nothing to do with the Windows VM's soundboard ([macropad.md](macropad.md), [virtualisation.md](virtualisation.md)): both can be used side by side.

It's three programs:

- **`pwsp-daemon`** does the playing and owns the virtual microphone. It starts with the session and needs no attention.
- **`pwsp-gui`**, "PWSP (Soundpad)" in the launcher, is the window.
- **`pwsp-cli`** does the same from a command, which is what a key bind runs.

## First-time setup

Nothing to install or switch on. After the first deploy with this module, log out and back in once, or run `systemctl --user start pwsp-daemon`: a deploy doesn't start a new session service by itself.

1. Put sound files in `~/Music/PWSP`, the folder the window starts with. More folders are added with the **+** in its left panel: it takes a folder, not files, so go into the folder and press **Open** with nothing selected (the files in it can't be picked). MP3, WAV, FLAC, Ogg, Opus and M4A all play.
2. In the app that should hear the sounds (Discord, a game), pick **PWSP Virtual Mic** as the microphone.
3. For your voice to go through the same microphone, pick your real one in the window's settings (the gear, **Select microphone**), and tick **Always remember microphone** so it's still picked after the daemon restarts. The daemon then feeds it into the virtual microphone along with the sounds. Without this, the app hears only the sounds.

With the Windows VM's voice changer ([virtualisation.md](virtualisation.md)), the microphone to pick in PWSP is **DubbingAI_Mic**, and the one to pick in the app is still **PWSP Virtual Mic**: the changed voice, the VM's soundboard and PWSP's sounds then all arrive together. An app left on DubbingAI_Mic hears everything but PWSP's sounds.

Never connect PWSP Virtual Mic back into the microphone PWSP listens to (a loopback into `dubbingai_sink`, say): the sound goes round in a circle and howls.

The default microphone isn't changed: apps that just use "the default" keep the one they had.

## Using it

In the window, click a folder, then a sound. The two sliders at the bottom are separate volumes: the speaker is what you hear, the microphone is what the others hear.

From a command:

```
pwsp-cli action play ~/Music/PWSP/bonk.mp3      # stops what's playing and plays this
pwsp-cli action play -c ~/Music/PWSP/bonk.mp3   # on top of what's playing
pwsp-cli action play -v 0.5 ~/Music/PWSP/bonk.mp3  # this sound at half volume
pwsp-cli action stop                            # silence
pwsp-cli set monitoring-volume 0.3              # what you hear
pwsp-cli set mic-volume 1.5                     # what the others hear; above 1 amplifies
pwsp-cli get state                              # Playing, Paused or Stopped
```

`pwsp-cli action --help`, `get --help` and `set --help` list the rest. A volume set this way lasts until the daemon restarts; `pwsp-cli action save-daemon-config` keeps it.

## On a key

A sound on a key is a Hyprland bind that runs `pwsp-cli`. On the macro pad, that's an entry in a profile's `keys` in `modules/desktop/macropad.nix` ([macropad.md](macropad.md)):

```nix
(exec "pwsp-cli action play $HOME/Music/PWSP/bonk.mp3")
(exec "pwsp-cli action stop")
```

A press starts the sound in a few hundredths of a second, with the window open or closed.

## Notes

- **The window's own Hotkeys page does nothing here.** PWSP reads its global hotkeys straight from the keyboards, which needs the user in the `input` group, and that group lets every program you run read everything typed. The daemon says so once in its log at start. Binds through Hyprland do the same job.
- **It doesn't follow caelestia's colours.** The window draws itself and only knows Light, Dark and System (its settings).
- **`soundpad://` links**: the launcher entry registers them, as upstream's does. Opening one, after the browser asks, downloads the sound file it names into `~/Music/PWSP`.
- The sounds live only on the machine they were put on. Nothing syncs `~/Music/PWSP`.
- Not in nixpkgs: it's built from source in `modules/desktop/soundpad/package.nix`, pinned to a release. A new version is a new `version`, `hash` and `cargoHash` there.
- Logs: `journalctl --user -u pwsp-daemon`.
