# Caelestia theming

caelestia-cli re-themes the desktop on every wallpaper/scheme change. Most of that is automatic (GTK/Qt, terminal, Hyprland, btop, fuzzel, Papirus folders). The apps below are integrated by this repo and each has something to know or do once.

How the integrations plug in (`modules/home/caelestia.nix`):
- **User templates** — files in `~/.config/caelestia/templates` with `{{ colour.hex }}`-style placeholders, rendered into `~/.local/state/caelestia/theme/` on every scheme change *and* on every home-manager activation (so a fresh deploy has colours without waiting for a wallpaper change).
- **`caelestia.postHooks`** — commands run in the background after every scheme change.

## Wallpapers (Proton Drive, `drive-sync`)

The wallpapers are large media files, so they aren't in the repo. They live in the `Wallpapers` folder on Proton Drive (`/my-files/Wallpapers`), are kept with the backups, and come down to `~/Pictures/Wallpapers` on every machine on each deploy.

> **Nothing in the repo provides wallpapers.** Make a `Wallpapers` folder in your own Proton Drive and put your images (or videos) in it — name one after `defaultWallpaper` (`W2.jpg`, unless your config repo's `variables.nix` says otherwise) to have a fresh install start on it. Without the folder everything still works and the wallpaper picker starts empty.

How it works:

- Every `deploy` ends with `drive-sync`, which brings `~/Pictures/Wallpapers` in line with `/my-files/Wallpapers`: files new or changed on the Drive are downloaded (compared by SHA-1, so an unchanged folder costs one listing), and files deleted from the Drive are deleted here. `drive-sync` also runs by hand, and `drive-sync --check` shows what it would do. Files copied into `~/Pictures/Wallpapers` by hand stay on that machine only; the sync never touches them.
- The bar's update icon counts files waiting on the Drive along with the commits (checked every two hours and on Check now), and its Deploy button brings them down even when there's no commit to deploy ([deploying.md](deploying.md#whats-not-deployed-yet)).
- To add or change a wallpaper for every machine, upload it to `/my-files/Wallpapers` (Proton's web or desktop app, or `proton-drive filesystem upload <file> /my-files/Wallpapers`) and deploy, or click Deploy in the bar.
- It uses the backups' Proton sign-in (`proton-drive auth login`, [backups.md](backups.md#setting-it-up)). A machine that isn't signed in, or is offline, skips it with a note, and the deploy carries on. A folder that doesn't exist on the Drive counts as empty.
- A fresh install starts on `defaultWallpaper`, so it has a colour scheme from the first login after the wallpapers arrive: the first deploy after signing in picks it, or else the next login. Once a wallpaper has been chosen, that's left alone.

## Shell GIFs (`home/caelestia.nix`)

The power menu's GIF (`session.gif`, in place of the shell's spinning girl) and the media player's GIF (`media.gif`, in place of its cat) live in the repo under `modules/home/caelestia-gifs/`. Home-manager links them to `~/.local/share/caelestia/gifs/` and points `~/.config/caelestia/shell.json` at them on every activation (with speeds `sessionGifSpeed = 1` and `mediaGifSpeedAdjustment = 120`, matching a 1-second 2-beat loop at 120 BPM). A GIF chosen in the shell's own settings is left alone.

## delta (`home/terminal.nix`)

- Diffs (`git diff`, `git show`, `git log -p`, and lazygit's) take their colours from the scheme: removed and added lines are the scheme's error and success colours faded into its background, and the code's own highlighting uses the terminal's colours, which caelestia already sets. The colours are written to `~/.local/state/caelestia/delta.gitconfig` on every scheme change and every deploy, and git includes that file.

## Spotube (`home/apps/spotube.nix`)

- Millennium, Spotube 6's built-in theme, has no custom colours (three fixed palettes), so the scheme's colours are patched into a copy of its binary in `~/.cache/caelestia/spotube`, and the `spotube` command runs that. On btrfs the copy is a reflink and takes next to no space. Delete the directory to drop it; the next launch makes it again.
- Not live: the copy is redone at launch when the scheme has changed, so a new scheme shows the next time Spotube starts. Light/dark does follow live (the theme mode is kept on "System"), but a switch while Spotube runs shows Spotube's stock palette for the new mode until it restarts.
- In light mode a few things stay plain white (raised buttons and cards): Spotube shares that white with the rest of the app, so it can't be patched on its own.
- The palette and theme mode are set in Spotube's settings at launch, so changing them there only lasts until the next launch. The very first start is on the default palette, where text on the accent stays white.
- Spotube 6.1 added installable themes (Settings > Appearance). The scheme's colours only show on Millennium, the built-in one: with another theme selected, Spotube looks the way that theme says.
- A Spotube update that moves the colours makes the rebuild fail at `spotube-palettes.json`, rather than silently leaving Spotube unthemed. Its colour table comes from millennium's `theme/Theme.kt` and needs updating with it.
- Packaged in the module itself until nixpkgs moves past 5.x; a rebuild warns once it has.
- Spotube 6 doesn't carry anything over from 5: it starts over in `~/.local/share/Spotube` (plugins are a new kind too, so the Spotify one needs installing and logging into again). 5's data is left behind in `~/.local/share/oss.krtirtho.spotube`.

## Vesktop (`home/apps/vesktop.nix`)

- caelestia writes `~/.config/vesktop/themes/caelestia.theme.css` on every scheme change. Vencord never enables a theme just because it exists, so every deploy adds it to Vencord's enabled themes (`enabledThemes` in `~/.config/vesktop/settings/settings.json`); a Vesktop that was already open needs a restart the first time.
- The DMs button shows the system's logo instead of caelestia's: a second theme, `succubios-logo.theme.css`, written and enabled by the same step, after caelestia's.
- The theme (Midnight) loads its base styles from `refact0r.github.io` when Vesktop starts: offline, only the colours apply.

## VSCodium (`home/apps/vscodium.nix`)

- The dots' theme extension is installed once from its `.vsix` and then left alone, so it can keep regenerating its own theme file. To move to a new extension version, delete `~/.vscode-oss/extensions/soramanew.caelestia-vscode-integration-*` so it reinstalls.
- The other extensions a new install starts with are the `extensions` list in `vscodium.nix` (Nix IDE and Claude Code). They're installed the same way, only when missing, and VSCodium keeps them up to date itself afterwards. Extensions added from the Extensions panel stay on that machine; to have one everywhere, add it to the list (it has to be in nixpkgs' `vscode-extensions`).

## Zen (`home/apps/zen.nix`)

- Colours come from CaelestiaZen, a community Sine mod that reads the scheme straight from `~/.local/state/caelestia/scheme.json` — not caelestia's CaelestiaFox extension, which is Firefox-only (upstream marks Zen theming won't-fix). If CaelestiaFox is installed in Zen, it does nothing and can be removed.
- Since 2.0 the mod also restyles Zen's interface (M3 Expressive: pill tabs, floating URL bar, FAB menu, ...). Its Sine settings switch that back to Zen's default look, or change shape and density. Website tinting is off (`caelestia.zen.tint` in `zen.nix`), so only the browser UI is themed.
- After the first deploy, restart Zen once: Sine's loader is part of the Zen package, so an already-running Zen doesn't have it. From then on it follows every scheme change live. After a CaelestiaZen bump, if the new version's look doesn't show up, `about:support` → **Clear Startup Cache** and restart.
- Light/dark follows the scheme: the mod switches Zen, and the light/dark preference websites see, whenever caelestia's mode changes. Turning off **Follow Caelestia light/dark** in its settings hands that back to Zen's own setting (Settings > Look and Feel).
- `profiles.ini` is Nix-managed, so `zenProfilePath` has to match the profile directory Zen actually uses; a mismatch opens a new empty profile (the old one stays on disk).
- Sine and the mod don't self-update (disabled on purpose — their files are Nix-managed). Sine moves with the zen-browser flake input; CaelestiaZen is pinned by rev/hash and bumped by hand.
- The extensions a new install starts with are the `extensions` list in `zen.nix`. Zen installs the missing ones from addons.mozilla.org on its next start after a deploy, and updates them itself from then on. In `about:addons` they can be switched off but not removed while they're on the list. Only the extensions are declared, not their settings: after a fresh install, sign in to Bitwarden and Proton VPN again and restore the rest from the backup of the profile (`~/.config/zen`). To add one, install it by hand, then copy its ID from `about:support` (Add-ons) and the last part of its addons.mozilla.org address into the list.
- A new install starts with no spaces and no essentials of the OS's: the browser is as Zen ships it, apart from the theme and the extensions. A config repo's `variables.nix` can list its own in `zenSpaces` (`variables.nix` here has an example), with the essentials of each; each space gets a container of the same name, so each keeps its own cookies and logins. Taking a space off the list, or the whole list away, removes nothing from a profile that already has it. `zen-spaces.py`, next to `zen.nix`, writes the listed ones into the profile when Zen isn't running: at boot, and every time Zen is started. So after a rebuild with Zen open, a change to the list shows once Zen is closed and opened again. On a new install of a machine that lists some, they're there before Zen's first start. On a machine whose spaces were made by hand, the first time takes the first space there as the first on the list, the second as the second and so on, whatever they were called, each keeping its tabs, its container and its logins; after that, reordering them in Zen changes nothing. A space on the list gets its name, icon and container's colour set back, and keeps whatever background it was given in Zen. An essential on the list that's missing from its space is added, and comes back if removed in Zen; one already pinned by hand on that site is kept as it is, so a different address for the same site there doesn't make a second one. Spaces, essentials and tabs made in Zen are left alone, but only exist on that machine; to have one everywhere, add it to the list (`uuidgen` for a new space's `id`). Only addresses are declared, not logins: after a fresh install each essential opens on its site's sign-in page.

## Helium (`home/apps/helium.nix`)

- A Chrome theme generated from the scheme, loaded unpacked on every start, so Helium gets caelestia's exact surface colours. (Not caelestia's own Chromium approach, the `BrowserThemeColor` policy: Chrome clamps policy themes to a mid-tone frame no matter how dark the seed.)
- Not live: Chrome reads themes only at startup, so a scheme change shows on Helium's next start. Accents (focus rings, buttons) stay Chrome's blue — themes have no slot for them.
- The first start after deploying shows an "Installed theme Caelestia" bar once; don't click Undo. Any policy that sets a theme colour would block this theme ("blocked by the administrator"), which is why caelestia's `enableChromium` is off.

## ZapZap (`home/apps/zapzap.nix`)

- WhatsApp Web: the `zapzap.css` template, linked into ZapZap's global customizations folder (`~/.local/share/ZapZap/customizations/global/css/caelestia.css`) and switched on in `ZapZap.conf` on every activation. It overrides WhatsApp's `--WDS-*` colour variables (list from Catppuccin's WhatsApp Web userstyle, mapped onto caelestia's Material roles).
- ZapZap's own window (menu bar, dialogs): ZapZap hardcodes its Qt palette, so the package is patched to overlay it with the rendered `zapzap-qt.json`. That means it builds locally instead of coming from the binary cache.
- Not live: both are read when ZapZap starts (the CSS also on a page reload, Ctrl+R). The logged-out QR/landing page keeps WhatsApp's cream background — it's hardcoded there, not a variable.
- Removing `caelestia.css` in ZapZap's Customizations settings only lasts until the next rebuild re-links it; disabling it there (the per-file toggle) sticks.

## Beeper (`home/apps/beeper.nix`)

- Beeper's own custom CSS feature: the `beeper.css` template, linked in as `~/.config/BeeperTexts/custom.css`. Nothing to switch on — Beeper loads that file whenever it exists. It maps caelestia's Material roles onto Beeper's colour variables (and fixes the few places Beeper hardcodes white text on the accent).
- Not live: Beeper reads the file at startup, and on **Reload custom CSS** in its command bar (or **Reload CSS** next to the custom CSS settings). Light/dark does follow the desktop live, as long as Beeper's theme stays on **System** (its default).
- Leave Beeper's colour themes (the monochrome and gradient ones in its appearance settings) on the default: they paint their own tints and gradients over the scheme.
- Beeper's **Open CSS file in editor** edits the rendered file, which the next scheme change overwrites; changes belong in the template in `beeper.nix`. **Reset CSS** deletes the link, so Beeper runs unthemed until the next rebuild puts it back.
- The onboarding and login screens' illustrations are images and keep their own colours.

## qBittorrent (`home/apps/qbittorrent.nix`)

- Nothing to do by hand. It's themed by caelestia's Qt theming: the CLI writes the colours and a config to `~/.config/qtengine/` on every scheme change, and the dots set `QT_QPA_PLATFORMTHEME=qtengine`.
- That only does something for an app that can load the qtengine plugin and the Darkly style the config names. Neither is installed desktop-wide, so the module puts both on qBittorrent's own plugin path, and other Qt apps are left as they were.
- Not live: restart qBittorrent to see a new scheme.
- The toolbar shows icons only. qtengine's own default makes toolbar labels overlap, so the module's copy is patched; right-click the toolbar to pick another style.

## Steam (`gaming/steam.nix`)

- Millennium (Steam client modding) plus the Material theme with its Matugen colour option, fed by the `steam-material.css` template. Colours and light/dark follow scheme changes live — the theme re-reads its colour file every 1.5s.
- First launch after deploying: Millennium may show its welcome dialog once. The active theme and colour option are set in `~/.config/millennium/config.json` on every activation, so picking another theme in Millennium only lasts until the next rebuild.
- Millennium hooks in by symlinking `~/.local/share/Steam/steamrt64/libXtst.so.6` (and `ubuntu12_64/libXtst.so.6`, for Steam's older client) on every Steam launch. If it's ever removed from `gaming/steam.nix`, delete those two symlinks by hand, or Steam keeps trying to load a library that's gone.
- Millennium and the theme are pinned (the `millennium-package` input's URL in `flake.nix`; rev + hash in `gaming/steam.nix`) with their in-app update checks off — bump them there. Millennium (v3.8.0) is built from nixpkgs' recipe at a fixed nixpkgs commit, against this system's nixpkgs.
- Steam updates itself, whatever is pinned here, and a Steam update can leave Millennium behind: Steam then looks stock in its main window (the store and community pages may still be themed), and `~/.local/share/Steam/logs/webhelper_js.txt` has a `SteamUI: ERROR` right after "Loading Millennium Software Development Kit". The fix is a newer Millennium: put the nixpkgs commit that has it in the `millennium-package` URL, `nix flake update millennium-package`, deploy, restart Steam. Steam's update of 20 December 2026 did this to Millennium 3.6.3.
- Steam renamed its client's CSS classes in its update of 20 December 2026. The theme uses the old names and Millennium translates them from its own table, which misses some: that part of Steam then stays stock while the rest is themed (the library's right-hand side kept Steam's blue-grey background). The missing ones go in `steamClassRenames` in `gaming/steam.nix`, old name to new, with how to find a new name.
- The store's header bar (Browse, Recommendations, ..., search) is recoloured by a few extra rules appended to the theme's `store.css` in `gaming/steam.nix` — the theme leaves it Steam-blue. They target Steam's hashed class names, which change when Steam rebuilds its store: if the bar turns blue again, those names need refreshing (the header renders into `[data-featuretarget="store-menu-v7"]`).

## Heroic (`gaming/heroic.nix`)

- Heroic's own custom themes: the `heroic.css` template, linked in as `~/.config/heroic/themes/caelestia.css`. Every colour variable Heroic has is set from the scheme (a custom theme starts with none of them), and the few things it colours on its own are overridden: scrollbars, the rules between sections, the log boxes, the glyphs in the round play and download icons.
- Not live: Heroic reads the theme when it starts, so a new scheme, or a switch between light and dark, shows the next time it's opened. Closing its window quits it, unless **Exit to System Tray** is on in its settings.
- Nothing to switch on. The themes folder (`~/.config/heroic/config.json`) and the chosen theme (`~/.config/heroic/store/config.json`) are set on every activation, so picking another one in **Accessibility → Select Theme**, or another folder in **Custom Themes Path**, only lasts until the next rebuild. Other `.css` themes dropped in `~/.config/heroic/themes` do show up in that list.
- The theme is chosen only once it has been rendered. A fresh install has no scheme until its first wallpaper, and Heroic is on its own default theme until the first `deploy` or boot after that.
- If Heroic ever opens white, with its text barely visible, the theme is chosen but Heroic no longer knows the folder: a Heroic left open across a deploy can save its older settings back over it. Close it and `deploy` (or reboot) to set it again.
- Warnings and the "planned" anti-cheat status are the scheme's tertiary colour, errors its error colour, and the hovered shade of each is a step towards the text colour. The scheme's own `yellow`, `red` and `green` follow the wallpaper and can come out as other hues, so they aren't used.
- What keeps its own colours: Heroic's logo and its placeholder cover art (images), and the stores' pages and sign-in pages, which are the stores' websites.
- Where Heroic has never run, its `config.json` is started with the themes folder and two of Heroic's own defaults (the Wine prefix folders). Heroic fills in every other setting it finds missing, but would save those two as empty.
