# Macro pad (`desktop/macropad.nix`)

A 12-key, 2-knob "mini keyboard" (USB `514c:8850`), used upright: three keys per row, four rows, knobs at the top. It has three profiles, switched on the pad itself.

The pad can only type keys, so it's set up in two halves:

- **The pad** sends a key combination nothing else uses, a different one for every key and knob on every profile. This is written to the pad once.
- **Hyprland** turns each combination into what the control does. The binds only apply to the pad, and keep working while the VM's screen holds the keyboard.

What a control does is therefore an edit in `modules/desktop/macropad.nix` and a rebuild. The pad itself only needs writing again if its own layout changes.

## First-time setup

After the first deploy with this module, unplug the pad and plug it back in (by cable), so the new permission applies. Then:

1. `macropad probe` should print `12 keys, 2 knobs` and what every key and knob is set to. If it warns about a different firmware, stop (Notes, below).
2. `macropad flash` writes the layout to all three profiles and reads it back. It refuses to write to a pad with another firmware, and before the first write it saves what the pad had to `~/.config/macropad-configurador/backups/before-first-flash.json`.
3. `macropad watch`, then press each key and turn each knob. It names the control it thinks sent each combination. If a name doesn't match the control you used, the pad's key numbering differs from `slotByPosition` in the module: fix the list, rebuild, flash again.
4. For the soundboard, give each sound its keybind in Dubbing AI (inside the VM): under the *Painéis de som* icon in the sidebar, open the soundboard, click the text under a sound (*Adicionar atalho*, or its current keybind) and press a key of profile 1 on the pad. The key makes the host press Ctrl+Alt+A (key 1) to Ctrl+Alt+L (key 12) inside the VM, and that is what Dubbing AI records. Then, under Settings → *Teclas de Atalho*, set *Parar sons* to Ctrl+Alt+S the same way, with a press of knob 2.

## The profiles

Keys are listed as they sit on the pad. Knob 1 is the volume on every profile: turn to change it, press to mute.

**1. Soundboard**

| | | |
|---|---|---|
| Sound 1 | Sound 2 | Sound 3 |
| Sound 4 | Sound 5 | Sound 6 |
| Sound 7 | Sound 8 | Sound 9 |
| Sound 10 | Sound 11 | Sound 12 |

Knob 2: microphone volume, press to stop whatever sound is playing. With the VM's virtual mic as the default input, the volume is for everything others hear from you, voice and sounds. The sound keys need the VM running; otherwise they show a notification.

**Hearing the sounds.** Everything the VM plays, your changed voice and the sounds, goes into the virtual microphone and nowhere else ([virtualisation.md](virtualisation.md)), so on its own a sound is heard only by the others. A sound key therefore also loops that microphone into your default output for as long as the sound lasts, plus a moment for the delay; it reads the length from Dubbing AI's keybind list in the VM, so it follows whatever sound is on the key. Pressing knob 2 closes the loop along with the sound.

- You hear exactly what the others hear, about 0.7 s after the key press. That's how long the audio takes through the VM.
- **Talking over a sound works**: the voice and the sounds are mixed before the virtual microphone, so the others hear both, the voice still changed. While the sound plays you also hear your own changed voice, equally late. That echo is why the loop only opens for sounds instead of staying open.
- While it's open it's in the volume mixer as "Soundboard monitor". A volume set there is remembered.
- It only opens for sounds started from the pad, not for ones clicked in Dubbing AI's window.

Which sound a key plays is Dubbing AI's setting, not this config's. As set on 2026-11-29, keys 1–12 are the first twelve sounds of the soundboard: uwu, mambo, Mini moan, Moan, Ara ara ma ma, Meow, Esqueci Minha Calcinha Aí, Posso te ligar…, Eu tô transando idiota, Ai meu cuzinho, bonk, kiss.

**2. Apps**

| | | |
|---|---|---|
| Vesktop | Beeper | Zen |
| VSCodium | Windows VM | Steam |
| kitty | Thunar | Spotube |
| Roblox (Sober) | Niflheim | ZapZap |

A key goes to the app's window if it has one, and starts the app if not. The Windows VM key also boots the VM when it's off. Knob 2: previous/next workspace, press for the app launcher.

**3. Desktop**

| | | |
|---|---|---|
| Previous track | Play/pause | Next track |
| Screenshot (region) | Screenshot (full) | Record screen |
| Clipboard history | Emoji picker | Colour picker |
| Mute microphone | Fullscreen | Lock |

Knob 2: monitor brightness, press for the session menu.

## Changing what a control does

Edit `profiles` at the top of `modules/desktop/macropad.nix` and deploy. Each profile has twelve `keys` in reading order, plus `knob1` and `knob2` with `left`, `press` and `right`. The helpers:

- `app "class:^(vesktop)$" (launch "vesktop")`: go to a window or start the app. The first part is a Hyprland window selector (`hyprctl clients` shows an open window's `class`; it has to match in full, `(?i)` ignores case). `launch` takes the name of the app's `.desktop` file.
- `exec "command"`: run a command.
- `shell "mediaToggle"`: one of caelestia-shell's shortcuts.
- `dispatch ''hl.dsp.window.close()''`: any Hyprland dispatcher, in Lua.
- `onLockScreen (...)`: the control also works on the lock screen.
- `null`: nothing.

## The pad's own settings

**Macro Pad** in the launcher (`macropad-configurator`) is an open-source configurator for this model, replacing the vendor's Windows program. Its interface is in Spanish: *Teclas* keys, *Capa* profile, *Aplicar* write to the pad, *Vaciar* clear, *Perfiles* backups, *Dispositivo* device.

- **Perfiles** lists backups. "SuccubiShell layout" is this config's layout; *Escribir* writes it to the pad, the same as `macropad flash`.
- Changing a key's combination in the app breaks its bind, since Hyprland still waits for the old one. Change what a control *does* in the module instead.
- **LEDs** doesn't apply to this pad: the tab sets a colour per key, which this firmware doesn't have, so it's switched off here and reports an error. Lighting is set as described below.

`macropad` is the same thing from a terminal: `probe`, `backup NAME`, `flash [FILE]`, `led N COLOUR [EFFECT]`, `restore FILE`, `watch`.

The pad's factory settings are saved in `~/.config/macropad-configurador/backups/factory-raw-2026-11-29.json`; `macropad restore` with that file puts them back (WASD-style keys on profile 1, F13–F24 on profile 2).

## Lighting

Each profile has its own lighting, and the firmware only offers a fixed palette: white, red, orange, yellow, green, cyan, blue, purple. There is no free RGB and nothing per key.

- A profile's `light` in `modules/desktop/macropad.nix` is its colour, written by `macropad flash`. Profile 1 is orange, the nearest the palette has to the Tartarus's 255 85 0, and profile 2 is white. A profile without `light` keeps whatever it has.
- `macropad led 1 orange` sets one profile directly. An effect can follow the colour: `on` (the default, every key lit), `off`, `press` (only the pressed key lights), `wave` and `wave-reverse` (a press sends a wave across the keys).
- The pad can't report its lighting, so this is the one setting that isn't read back after writing, and the factory backup doesn't include it.

## Notes

- **Only write to this pad with the tools from this config.** USB id `514c:8850` is sold with at least two firmwares that store key bindings differently, and a pad accepts the wrong kind without an error and then sends nothing for every key written. `ch57x-keyboard-tool` picks the wrong kind for this id ([its issue #194](https://github.com/kriomant/ch57x-keyboard-tool/issues/194)), and so does the configurator as its author publishes it. The build here is patched to this pad's kind (`modules/desktop/macropad/k884x.py`), and `macropad flash` and `restore` first read the pad's own settings and refuse if they're stored the other way. A dead key isn't permanent: writing it again in the right format brings it back.
- The pad sends Ctrl, Shift or Ctrl+Shift (one per profile) with F13–F24 for the keys and six Japanese/Korean-keyboard keys for the knobs. No Alt or Super on purpose: the focused app still sees the modifiers, and a lone Alt opens menu bars, a lone Super the launcher, and Ctrl+Alt releases the VM's keyboard.
- Dubbing AI's keybind recorder only takes a modifier with a letter or digit. It ignores keys like End or F13 and records F1 as "P", and it misses presses shorter than about 200 ms. Hence Ctrl+Alt+letter, held for 200 ms (`vmKey` in the module).
- The binds match the pad by the name Hyprland gives it, `usb-composite-device-keyboard` (`hyprctl devices`). Another device with that generic name would trigger them too.
- The configurator is a small one-person project, pinned to a commit that was read in full; what's patched is listed in `modules/desktop/macropad/package.nix`.
- Programming works over the cable only.
