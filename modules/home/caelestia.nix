{ config, pkgs, lib, inputs, isLaptop, lowMemory, ... }:

# caelestia-shell (bar, launcher, lock screen, notifications, wallpaper
# picker, ...) and caelestia-cli, which drives its dynamic theming: on every
# wallpaper/scheme change the CLI re-themes GTK/Qt, the terminal, Hyprland
# and so on, and renders the user templates in ~/.config/caelestia/templates.
#
# Per-app integrations live with each app (home/apps/*.nix,
# gaming/steam.nix) and plug in through that templates folder and the
# `caelestia.postHooks` option defined here. System-level pieces (fonts,
# dconf, sudo rule for papirus-folders) are in desktop/caelestia.nix.
let
  # Initial ~/.config/caelestia/shell.json. Seeded once instead of managed —
  # see seedCaelestiaShellConfig below. Brightness (bar scrolling, the OSD)
  # and the battery icon are on only on laptops (isLaptop in the machine's
  # hosts/<name>/variables.nix): the desktop has no backlight or battery.
  caelestiaShellSettings = {
    bar.scrollActions.brightness = isLaptop;
    # Which status icons show in the bar. The schema's `statusIcons` list
    # replaced the older `bar.status` object (an unknown key there is what
    # triggers the shell's "unknown config" notification). Reloads replace
    # the whole list rather than merging by id, so every default entry has
    # to be listed, even though only battery can differ from its default.
    bar.statusIcons = [
      { id = "lockStatus"; enabled = true; }
      { id = "audio"; enabled = true; }
      { id = "microphone"; enabled = false; }
      { id = "kbLayout"; enabled = false; }
      { id = "network"; enabled = true; }
      { id = "bluetooth"; enabled = true; }
      { id = "battery"; enabled = isLaptop; }
    ];
    # Which modules show in the bar — same list shape, and the full default
    # list for the same reason.
    bar.entries = [
      { id = "logo"; enabled = true; }
      { id = "workspaces"; enabled = true; }
      { id = "spacer"; enabled = true; }
      { id = "activeWindow"; enabled = true; }
      { id = "spacer"; enabled = true; }
      { id = "tray"; enabled = true; }
      { id = "clock"; enabled = true; }
      { id = "statusIcons"; enabled = true; }
      { id = "power"; enabled = true; }
    ];
    # Only workspaces that have windows (plus the one you're on) in the bar.
    # Hyprland already removes a workspace once you leave it empty, but the
    # bar's default (true) always draws a fixed row of numbered slots,
    # empty or not.
    bar.workspaces.showUnoccupied = false;
    osd.enableBrightness = isLaptop;
    # Celsius and 24-hour time regardless of locale (both default to Auto,
    # a locale-based guess, which en_US turns into °F and a 12-hour clock).
    # Enums since shell e72df8e (2026-11-15); they replaced the booleans
    # useFahrenheit/useTwelveHourClock, which it now ignores.
    services.weatherUnits = "Celsius";
    services.clockFormat = "TwentyFourHour";
    paths.sessionGif = "${shellGifsDir}/session.gif";
    paths.mediaGif = "${shellGifsDir}/media.gif";
    general.sessionGifSpeed = 1;
    general.mediaGifSpeedAdjustment = 120;
  };
  caelestiaShellSettingsFile = pkgs.writeText "caelestia-shell-seed.json" (builtins.toJSON caelestiaShellSettings);

  # SuccubiOS's version, as the settings window's About page says it: the
  # one line of the VERSION file at the top of the repo.
  succubiosVersion = lib.removeSuffix "\n" (builtins.readFile ../../VERSION);

  # GTK's "animations" setting, which apps take as the desktop asking for
  # reduced motion (Zen among them, home/apps/zen.nix). Game mode turns it
  # off and back on; with lowMemory it stays off (dconf.settings below),
  # so leaving game mode doesn't touch it.
  gtkAnimationsKey = "/org/gnome/desktop/interface/enable-animations";
  gtkAnimationsOff = ''Quickshell.execDetached(["${pkgs.dconf}/bin/dconf", "write", "${gtkAnimationsKey}", "false"]);'';
  gtkAnimationsRestore = lib.optionalString (!lowMemory)
    ''Quickshell.execDetached(["${pkgs.dconf}/bin/dconf", "reset", "${gtkAnimationsKey}"]);'';

  # kitty's background opaque in game mode, like every other window there:
  # its config includes game-mode.conf when it exists (home/terminal.nix),
  # and SIGUSR1 makes every open kitty read its config again. Its process
  # is named .kitty-wrapped (the nixpkgs wrapper). "off" with no file
  # there does nothing, so the shell starting with game mode off doesn't
  # make every kitty reload. The config folder is looked up when it runs,
  # not written in here: with the user's home in it, the script, and the
  # shell package it's patched into, would be different for every
  # username, and an install for someone else would build the shell again
  # instead of copying it from the stick (installer/live.nix).
  kittyGameMode = pkgs.writeShellScript "kitty-game-mode" ''
    conf="''${XDG_CONFIG_HOME:-$HOME/.config}/kitty/game-mode.conf"
    if [ "$1" = on ]; then
      echo "background_opacity 1.0" > "$conf"
    else
      [ -e "$conf" ] || exit 0
      rm -f "$conf"
    fi
    ${pkgs.procps}/bin/pkill -USR1 -x '\.?kitty(-wrapped)?' || true
  '';

  # When the shell's GIFs are hidden (see the patch that uses it): with
  # lowMemory always, otherwise while game mode is on.
  gifsOff = if lowMemory then "true" else "CState.RuntimeState.gameMode";

  # And when the shell's panels keep their shape as they open (see the
  # ContentWindow.qml patch below), for a file that imports the state as
  # `State`.
  panelsStill = if lowMemory then "true" else "State.RuntimeState.gameMode";

  # The same condition for the shell's transparency, off wherever blur is
  # (see the Colours.qml patch below).
  shellOpaque = gifsOff;

  # What game mode does outside Hyprland and the shell, on and off.
  gameModeAppsOn = ''${gtkAnimationsOff}
        Quickshell.execDetached(["${kittyGameMode}", "on"]);'';
  gameModeAppsOff = ''${gtkAnimationsRestore}
            Quickshell.execDetached(["${kittyGameMode}", "off"]);'';

  # The shell's two GIFs: the power menu's (in place of its spinning girl)
  # and the media player's (in place of its cat). Kept in ./caelestia-gifs/
  # and linked into ~/.local/share/caelestia/gifs/ below.
  #
  # Speeds: the power menu's GIF plays at general.sessionGifSpeed (the
  # shell's 0.7 slows down its own very fast spin; 1 plays ours at its own
  # pace); the media player's at the music's BPM divided by
  # general.mediaGifSpeedAdjustment (the shell's 300 suits its cat's quick
  # two-frame loop; at 120 ours plays at its own speed for a 120 BPM song,
  # so a one-second loop made of two beats stays on the beat at any tempo).
  shellGifsDir = "${config.xdg.dataHome}/caelestia/gifs";
  legacyShellGifsDir = "${config.home.homeDirectory}/Pictures/GIFs";

  # caelestia-cli, patched. Its Thunar style (templates/thunar.css, rendered
  # into ~/.config/gtk-3.0 and gtk-4.0) has the file view and the sidebar
  # start invisible and fade in through an animation; with GTK's
  # animations off (game mode, lowMemory: gtkAnimationsKey below) GTK
  # skips animations, so they never appeared: an empty Thunar. Visible by
  # default instead, and the animation fades in from invisible (`both`
  # holds that first frame through its delay), so with animations on it
  # looks the same. The shell's with-cli package takes this one too, since
  # the shell runs its own copy on wallpaper changes. Added to the
  # package's own patchPhase, which replaces the default one, so a
  # postPatch would never run.
  caelestiaCli = inputs.caelestia-shell.inputs.caelestia-cli.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs (old: {
    patchPhase = (old.patchPhase or "") + ''

      substituteInPlace src/caelestia/data/templates/thunar.css \
        --replace-fail '    opacity: 0;
      ' "" \
        --replace-fail 'ease forwards;' 'ease both;' \
        --replace-fail '@keyframes fading {' '@keyframes fading {
          from {
              opacity: 0;
          }'
    '';
  });

  # A Python interpreter that can import caelestia-cli's own modules (its
  # site-packages plus dependencies, the same set its wrapper loads), so
  # renderCaelestiaTemplates can call the CLI's real rendering code.
  caelestiaCliPython = let
    cli = config.programs.caelestia.cli.package;
    python = lib.findFirst (p: (p.pname or "") == "python3") pkgs.python3 cli.propagatedBuildInputs;
    modules = python.pkgs.requiredPythonModules (builtins.filter (p: p ? pythonModule) cli.propagatedBuildInputs);
  in pkgs.writeShellScript "caelestia-cli-python" ''
    export PYTHONPATH=${lib.makeSearchPath python.sitePackages ([ cli ] ++ modules)}
    exec ${python.interpreter} "$@"
  '';
in
{
  imports = [ inputs.caelestia-shell.homeManagerModules.default ];

  # The CLI has a single postHook string, run through a shell after every
  # scheme change. Modules add their own commands here instead, and they're
  # joined below. Each is started in the background, so a slow one can't
  # hold up the scheme change or the others.
  options.caelestia.postHooks = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = "Shell commands run in the background after every caelestia scheme change.";
  };

  config = {
    programs.caelestia = {
      enable = true;
      cli.enable = true;
      # Patched (caelestiaCli above); the shell's own copy too (package).
      cli.package = caelestiaCli;

      # The module would run the shell as a systemd user service tied to
      # graphical-session.target, but that target never activates here
      # (greetd execs Hyprland directly — see desktop/session.nix). The
      # shell really starts from the dots' hypr/hyprland/execs.lua
      # (`caelestia shell -d`), as a Hyprland child. So the unit would be
      # dead weight, and any env vars must be set through hl.env() in
      # hypr-user.lua (home/hyprland.nix) to reach the shell.
      systemd.enable = false;

      # Patched so the "Keep awake" toggle (utilities panel) actually stops
      # the shell's idle timeouts (lock at 3min, screen off at 5min, ...).
      #
      # Upstream, the toggle puts a Wayland idle inhibitor on an invisible
      # 0x0 window (daemons/IdleInhibit.qml), and the IdleMonitors are
      # meant to respect it. But a 0x0 window never gets a buffer, so it's
      # never mapped, and Hyprland ignores inhibitors on unmapped surfaces
      # (recheckIdleInhibitorStatus() in src/managers/input/IdleInhibitor.cpp).
      # The toggle flips but nothing is inhibited; it only seemed to work
      # while media played, because general.idle.inhibitWhenAudio pauses
      # the timeouts then. The patch makes IdleMonitors check the toggle's
      # state (RuntimeState.inhibitIdle) directly. The import is qualified
      # so nothing in Caelestia.State can shadow a type the file already
      # uses from its other imports.
      #
      # Still needed as of shell e72df8e (2026-11-15), which moved both
      # files from modules/ and services/ into daemons/: the inhibitor is
      # still on a 0x0 window.
      #
      # Also patched: the battery popout and bar icon on a laptop with a
      # charge limit (system/power.nix). Plugged in and held at or above
      # the limit, the battery isn't charging and never will be full. The
      # ASUS firmware's status for that flips every few seconds between
      # "Not charging" and "Discharging", and UPower passes it on as
      # "pending charge" (or "fully charged" from 90% up) and
      # "discharging" with no time to empty, since the charger is in. The
      # popout only knows "has a time", "is at 100%" and otherwise
      # "Calculating time until charged...", so it said that for as long
      # as the charger was in, and the icon flickered between charging
      # and not. Now, on the charger, anything but "charging" below 100%
      # is "Plugged in, not charging", and the icon has the bolt only
      # while it really charges.
      #
      # Also added: the count of ~/.succubi-os commits not deployed on this
      # machine (system/nix.nix's succubi-updates writes it), as an icon with
      # the number as a badge, the last of the status icons (dimmed and
      # without the badge at 0, `sync` while deploying, a dot when running
      # uncommitted changes). Hovering it lists the commits, or says "Up to date!", with Check now
      # and Deploy buttons; Deploy (enabled when there's something to deploy)
      # pulls and deploys them (deploy-from-bar, with polkit's password dialog). The settings window's
      # Updates page says the same, with the same two buttons, the whole
      # list and what the machine runs now. The QML is in ./caelestia-succubi-updates. It's
      # in the code, not the statusIcons list above, because shell.json is
      # only seeded once: a new entry there wouldn't reach the machines
      # that already have one.
      #
      # And, just above it, the same way: the health icon for the backups,
      # snapshots and drives (system/disk-health.nix's system-health writes
      # what it shows). Dimmed when all is well, the error colour when
      # something needs doing; hovering lists each check, with Check now
      # and Back up now buttons. The QML is in ./caelestia-system-health.
      package = (inputs.caelestia-shell.packages.${pkgs.stdenv.hostPlatform.system}.with-cli.override {
        caelestia-cli = caelestiaCli;
      }).overrideAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          substituteInPlace daemons/IdleMonitors.qml \
            --replace-fail 'import Caelestia.Services' 'import Caelestia.Services
          import Caelestia.State as State' \
            --replace-fail 'readonly property bool enabled: {' 'readonly property bool enabled: {
                  if (State.RuntimeState.inhibitIdle)
                      return false;'

          substituteInPlace modules/bar/popouts/Battery.qml \
            --replace-fail 'return Tr.tr("Calculating time until charged...");' 'if (dev.state !== UPowerDeviceState.Charging)
                          return Tr.tr("Plugged in, not charging");
                      return Tr.tr("Calculating time until charged...");'
          substituteInPlace modules/bar/components/status/BatteryStatus.qml \
            --replace-fail '[UPowerDeviceState.Charging, UPowerDeviceState.FullyCharged, UPowerDeviceState.PendingCharge].includes(UPower.displayDevice.state)' 'UPower.displayDevice.state === UPowerDeviceState.Charging'

          # Brightness 0 in the shell (slider, scroll, brightness keys) is
          # 1% on the backlight: at a raw 0 intel_backlight turns the panel
          # off. The clamp is here because brightnessctl's -n floor reads
          # "1%" as a raw 1, and as a separate argument (-n 1%) it isn't
          # read at all and swallows the command after it.
          substituteInPlace services/Brightness.qml \
            --replace-fail '["brightnessctl", "s", `''${rounded}%`]' '["brightnessctl", "s", `''${Math.max(1, rounded)}%`]'

          # The logo at the top of the bar (system/branding.nix), bigger:
          # 32px of the bar's 40 instead of 19. Upstream sizes a distro
          # logo for a compact glyph like the snowflake, and ours is mostly
          # wingspan, so at 19px the heart was a few pixels. The caelestia
          # logo's own size (1.6) is left alone.
          substituteInPlace modules/bar/components/OsIcon.qml \
            --replace-fail 'Tokens.font.body.large.pointSize * 1.2)' 'Tokens.font.body.large.pointSize * 2)'

          # quickshell never stops a Process's command when it exits, on
          # SIGTERM or SIGKILL, so every bar that ended (a deploy's restart,
          # a logout, `caelestia shell -k`) left its `nmcli monitor` running
          # forever: 20 of them after an evening on one laptop. setpriv
          # has the kernel send it SIGTERM when its parent, the bar, dies.
          # It execs nmcli, so the bar still reads nmcli's own output. The
          # VPN one runs only while a VPN provider is selected.
          substituteInPlace services/Nmcli.qml services/VPN.qml \
            --replace-fail 'command: ["nmcli", "monitor"]' 'command: ["${pkgs.util-linux}/bin/setpriv", "--pdeathsig", "TERM", "--", "nmcli", "monitor"]'

          # Game mode (utilities panel) applies a list of Hyprland options:
          # animations, blur, shadows, gaps and rounding off, tearing
          # allowed. A low-memory machine (lowMemory, home/hyprland.nix) has
          # two more, which are rules rather than options and so can't go
          # in that list: windows opaque (instead of the dots' 0.95, which
          # without blur costs nothing measurable but shows the wallpaper
          # sharply through text), and no gaps around a window alone on its workspace
          # (the dots keep 20px there). Game mode now adds the same rules,
          # replacing the dots' ones. Turning it off reloads Hyprland's
          # config, which puts the dots' rules back; a reload while it's
          # on applies them again, like its options.
          substituteInPlace daemons/GameMode.qml \
            --replace-fail 'Hypr.extras.applyOptions(GlobalConfig.utilities.gameMode.options);' 'Hypr.extras.applyOptions(GlobalConfig.utilities.gameMode.options);
                  Quickshell.execDetached(["hyprctl", "eval", "hl.window_rule({ match = { fullscreen = false }, opacity = \"1.0 override\" }) hl.workspace_rule({ workspace = \"w[tv1]s[false]\", gaps_out = 0 }) hl.workspace_rule({ workspace = \"f[1]s[false]\", gaps_out = 0 })"]);'

          # The frame around the screen is meant to lose its rounded
          # corners in game mode too, but upstream asks `GameMode.enabled`,
          # and GameMode is the daemon's type (daemons/GameMode.qml), not
          # an object with that property: always undefined, so the frame
          # stayed rounded. The state is RuntimeState.gameMode, as
          # elsewhere in the shell. Imported qualified, as in IdleMonitors
          # above. Still in shell e72df8e (2026-11-15).
          substituteInPlace modules/drawers/ContentWindow.qml \
            --replace-fail 'import qs.daemons' 'import qs.daemons
          import Caelestia.State as State' \
            --replace-fail '(GameMode.enabled && ' '(State.RuntimeState.gameMode && '

          # Where that frame is square, so is what hangs from it: the
          # launcher, the dashboard, the bar's popouts and the other panels
          # kept their rounded corners, and the curve they join the frame
          # with, next to a frame without any. Square in game mode, when
          # it turns rounding off, and wherever the frame's rounding is 0,
          # as with lowMemory (lowMemoryCaelestiaSettings, below).
          substituteInPlace modules/drawers/ContentWindow.qml \
            --replace-fail '    readonly property real borderRounding: ' '    readonly property bool squared: (State.RuntimeState.gameMode && GlobalConfig.utilities.gameMode.options["decoration:rounding"] === 0) || contentItem.Config.border.rounding === 0
              readonly property real borderRounding: ' \
            --replace-fail 'radius: Tokens.rounding.extraLarge' 'radius: root.squared ? 0 : Tokens.rounding.extraLarge' \
            --replace-fail 'smoothing: root.contentItem.Config.border.smoothing' 'smoothing: root.squared ? 0 : root.contentItem.Config.border.smoothing'

          # With their slide gone (the next patch), those panels still
          # moved: the shell stretches a panel by how fast it travels, and
          # a panel that appears at once then grows as its content loads
          # was pulled about 1% out of shape and sprang back over a quarter
          # of a second, most visibly the utilities panel in the bottom
          # right corner. That stretch isn't an animation with a duration,
          # so nothing below reaches it: its scale is 0 instead, in game
          # mode and with lowMemory.
          substituteInPlace modules/drawers/ContentWindow.qml \
            --replace-fail 'deformScale: (deformAmount * Config.appearance.deformScale) / 10000' 'deformScale: ${panelsStill} ? 0 : (deformAmount * Config.appearance.deformScale) / 10000'

          # Game mode turns Hyprland's animations off; this does the same
          # for the shell's own. Nearly all of them (500+) go through three
          # shared components, Anim, CAnim and AnchorAnim, whose duration
          # becomes 0 while it's on: drawers, popouts and the rest still
          # open and close, just at once. The bar's popouts size
          # themselves with a length of their own (Wrapper/ClipWrapper),
          # zeroed the same way, as is the utilities panel's. Left alone: the few with a fixed duration
          # (keyboard-layout popout, the nexus logo, loading spinners),
          # and the config's duration scale, which the shell would save
          # to shell.json. Imported as CState: Wrapper.qml uses QtQuick's
          # State type, which a `State` alias would hide.
          for f in components/Anim.qml components/AnchorAnim.qml; do
            substituteInPlace $f \
              --replace-fail 'import Caelestia.Config' 'import Caelestia.Config
          import Caelestia.State as CState' \
              --replace-fail '    duration: {' '    duration: {
                  if (CState.RuntimeState.gameMode)
                      return 0;'
          done
          substituteInPlace components/CAnim.qml \
            --replace-fail 'import Caelestia.Config' 'import Caelestia.Config
          import Caelestia.State as CState' \
            --replace-fail 'duration: Tokens' 'duration: CState.RuntimeState.gameMode ? 0 : Tokens'
          substituteInPlace modules/bar/popouts/Wrapper.qml \
            --replace-fail 'import Caelestia.Config' 'import Caelestia.Config
          import Caelestia.State as CState' \
            --replace-fail 'duration: root.animLength' 'duration: CState.RuntimeState.gameMode ? 0 : root.animLength'
          substituteInPlace modules/bar/popouts/ClipWrapper.qml \
            --replace-fail 'import Quickshell
          import qs.components' 'import Quickshell
          import Caelestia.State as CState
          import qs.components' \
            --replace-fail 'duration: content.animLength' 'duration: CState.RuntimeState.gameMode ? 0 : content.animLength'
          # The utilities panel widens to sit under the sidebar when that
          # opens, with a length of its own too (twice: there and back).
          substituteInPlace modules/utilities/Wrapper.qml \
            --replace-fail 'import Caelestia.Config' 'import Caelestia.Config
          import Caelestia.State as CState' \
            --replace-fail 'duration: Tokens.anim.durations.expressiveDefaultSpatial / 2
                          easing: Tokens.anim.standardAccel' 'duration: CState.RuntimeState.gameMode ? 0 : Tokens.anim.durations.expressiveDefaultSpatial / 2
                          easing: Tokens.anim.standardAccel' \
            --replace-fail 'duration: Tokens.anim.durations.expressiveDefaultSpatial / 2
                          easing: Tokens.anim.standardDecel' 'duration: CState.RuntimeState.gameMode ? 0 : Tokens.anim.durations.expressiveDefaultSpatial / 2
                          easing: Tokens.anim.standardDecel'

          # The power menu's and the media player's GIFs (caelestia-gifs/)
          # gone in game mode, and always with lowMemory: not loaded at all,
          # so nothing is decoded or kept in memory for them, rather than
          # frozen on a frame. The power menu already does without one when
          # its path is empty; the media player's space stays empty. The
          # media player also lets go of the beat tracker, which analyses
          # the audio only to pace its GIF to the music.
          for f in modules/dashboard/dash/Media.qml modules/session/Content.qml; do
            substituteInPlace $f \
              --replace-fail 'import Caelestia.Config' 'import Caelestia.Config
          import Caelestia.State as CState'
          done
          substituteInPlace modules/dashboard/dash/Media.qml \
            --replace-fail 'source: Paths.absolutePath(Config.paths.mediaGif)' 'source: ${gifsOff} ? "" : Paths.absolutePath(Config.paths.mediaGif)
                  visible: !(${gifsOff})' \
            --replace-fail 'service: Audio.beatTracker' 'service: ${gifsOff} ? null : Audio.beatTracker'
          substituteInPlace modules/session/Content.qml \
            --replace-fail 'active: Config.paths.sessionGif.trim() !== ""' 'active: !(${gifsOff}) && Config.paths.sessionGif.trim() !== ""'

          # The shell's own transparency (Wallpaper & style, in its
          # settings) off in game mode, and always with lowMemory, like
          # the windows' above. It's made to sit on blur, which is off
          # there: without it the bar, the panels and the lock screen
          # show the wallpaper and the windows behind sharply through
          # their text. The setting itself is left alone, so it's back
          # as game mode goes off, and its switch in the settings shows
          # the setting rather than what's in effect, or it would read
          # off in game mode and turn the setting off when clicked on.
          substituteInPlace services/Colours.qml \
            --replace-fail 'import Caelestia.Config' 'import Caelestia.Config
          import Caelestia.State as CState' \
            --replace-fail 'readonly property bool enabled: Tokens.transparency.enabled' 'readonly property bool enabled: Tokens.transparency.enabled && !(${shellOpaque})'
          substituteInPlace modules/nexus/pages/WallpaperAndStyle.qml \
            --replace-fail 'checked: Colours.transparency.enabled' 'checked: GlobalConfig.appearance.transparency.enabled'

          # Game mode also tells apps to cut their animations, through
          # GTK's animations setting (gtkAnimationsKey above), which they
          # follow live, and makes kitty's background opaque
          # (kittyGameMode). Undone when it's turned off, and when the
          # shell starts with it off, in case the shell went down with it
          # on.
          substituteInPlace daemons/GameMode.qml \
            --replace-fail 'function applyGameMode(): void {' 'function applyGameMode(): void {
                  ${gameModeAppsOn}' \
            --replace-fail 'Hypr.extras.message("reload");' 'Hypr.extras.message("reload");
                      ${gameModeAppsOff}' \
            --replace-fail 'Component.onCompleted: syncState(false)' 'Component.onCompleted: {
                  if (!RuntimeState.gameMode) {
                      ${gameModeAppsOff}
                  }
                  syncState(false);
              }'

          cp ${./caelestia-succubi-updates/SuccubiUpdates.qml} services/SuccubiUpdates.qml
          cp ${./caelestia-succubi-updates/SuccubiUpdatesStatus.qml} modules/bar/components/status/SuccubiUpdatesStatus.qml
          cp ${./caelestia-succubi-updates/SuccubiUpdatesPopout.qml} modules/bar/popouts/SuccubiUpdatesPopout.qml
          cp ${./caelestia-system-health/SystemHealth.qml} services/SystemHealth.qml
          cp ${./caelestia-system-health/SystemHealthStatus.qml} modules/bar/components/status/SystemHealthStatus.qml
          cp ${./caelestia-system-health/SystemHealthPopout.qml} modules/bar/popouts/SystemHealthPopout.qml

          # The settings window's Updates page, where the shell has a
          # "Page under construction": what the bar's popout says, with its
          # two buttons. And no Plugins page, which is another of those, for
          # plugins the shell doesn't have yet. The window finds a page's
          # content by its place in the list, so both lists change alike.
          cp ${./caelestia-succubi-updates/UpdatesPage.qml} modules/nexus/pages/UpdatesPage.qml
          substituteInPlace modules/nexus/PageRegistry.qml \
            --replace-fail 'description: Tr.tr("System updates"),' 'description: "Commits to deploy, running version",' \
            --replace-fail '        {
                      label: Tr.tr("Plugins"),
                      icon: "extension",
                      description: Tr.tr("Manage plugins"),
                      category: "system"
                  },
          ' ""
          substituteInPlace modules/nexus/PageCompRegistry.qml \
            --replace-fail '        Component {
                      PlaceholderComp {}
                  },
                  Component {
                      PlaceholderComp {}
                  },' '        Component {
                      // Updates
                      StackPage {
                          Component {
                              UpdatesPage {}
                          }
                      }
                  },'

          # No fade-out for an item a list drops, in the launcher's results
          # and the lock screen's notifications. With one, a list that
          # changed again while an item was still fading (typing on, a
          # second notification going) could leave that item where it was
          # for good, drawn over the one that took its place. It goes at
          # once now, and the others still slide into place. In the
          # launcher the list turns its own fade-out on after the first
          # search, which is taken out too.
          substituteInPlace modules/launcher/AppList.qml \
            --replace-fail 'targets: [root.add, root.remove]' 'targets: [root.add]' \
            --replace-fail '    remove: Transition {
                  enabled: !root.state' '    remove: Transition {
                  enabled: false'
          substituteInPlace modules/lock/NotifDock.qml \
            --replace-fail 'remove: Transition {' 'remove: Transition {
                          enabled: false'

          # The settings window's About page is about SuccubiOS: its logo,
          # still (the system's, in the scheme's colour, as in the bar),
          # where the shell's own was, animated; its name and version
          # (../../VERSION) under it, where the shell's were; and its
          # version once more among the software, under the shell's. Its
          # "Plugins" section goes: the shell has no plugins yet, so all
          # it said was "Loaded plugins: 0" (upstream's own note there:
          # "Plugin support is not wired up yet; always 0 for now"), as
          # the window's Plugins page did before it was taken out.
          substituteInPlace modules/nexus/pages/AboutPage.qml \
            --replace-fail 'import qs.utils' 'import qs.utils
          import qs.components.effects' \
            --replace-fail 'AnimatedLogo {' 'ColouredIcon {
                              source: SysInfo.osLogo
                              implicitSize: 112
                              colour: Colours.palette.m3primary' \
            --replace-fail 'text: "Caelestia"' 'text: "SuccubiOS"' \
            --replace-fail 'text: CUtils.version ? `v''${CUtils.version}` : "…"' 'text: "v${succubiosVersion}"' \
            --replace-fail 'value: CUtils.version || "…"' 'value: CUtils.version || "…"
                  }

                  InfoRow {
                      label: "SuccubiOS"
                      value: "${succubiosVersion}"' \
            --replace-fail '        // Plugins
                  SectionHeader {
                      text: Tr.tr("Plugins")
                  }

                  InfoRow {
                      first: true
                      last: true
                      label: Tr.tr("Loaded plugins")
                      value: root.pluginCount.toString()
                  }
          ' "" \
            --replace-fail '    // Plugin support is not wired up yet; always 0 for now
              readonly property int pluginCount: 0

          ' ""

          # The shell's pickers (the profile picture, a wallpaper from a
          # file) open the system's file picker, the one every app opens,
          # in place of the shell's own file browser. The file has to be
          # there to be replaced: under another name, the shell would go
          # back to its own without a word.
          test -f components/filedialog/FileDialog.qml
          cp ${./caelestia-file-dialog/FileDialog.qml} components/filedialog/FileDialog.qml
          substituteInPlace components/filedialog/FileDialog.qml \
            --replace-fail '@zenity@' '${pkgs.zenity}/bin/zenity'

          # The settings window's "This computer" page (who uses the
          # machine: name, time zone, language, SSH keys), first under
          # System. The window finds a page's content by its place in the
          # list, so both lists get it at the same place.
          cp ${./caelestia-settings/SuccubiSettings.qml} services/SuccubiSettings.qml
          cp ${./caelestia-settings/ThisComputerPage.qml} modules/nexus/pages/ThisComputerPage.qml
          substituteInPlace modules/nexus/PageRegistry.qml \
            --replace-fail '        // System' '        // System
                  {
                      label: "This computer",
                      icon: "computer",
                      description: "User, time zone, language, remote access",
                      category: "system"
                  },'
          substituteInPlace modules/nexus/PageCompRegistry.qml \
            --replace-fail '        // System' '        // System
                  Component {
                      // This computer
                      StackPage {
                          Component {
                              ThisComputerPage {}
                          }
                      }
                  },'
          substituteInPlace modules/bar/components/StatusIcons.qml \
            --replace-fail '        }
              }

              component EntryWrapper: Item {' '        }

                  SystemHealthStatus {
                      Layout.alignment: Qt.AlignHCenter
                      Layout.topMargin: root.lastPresent >= 0 ? root.spacing : 0
                      colour: root.colour
                  }

                  SuccubiUpdatesStatus {
                      Layout.alignment: Qt.AlignHCenter
                      Layout.topMargin: root.lastPresent >= 0 || SystemHealth.available ? root.spacing - badgeOverhang : 0
                      colour: root.colour
                  }
              }

              component EntryWrapper: Item {'
          substituteInPlace modules/bar/popouts/Content.qml \
            --replace-fail '            sourceComponent: LockStatus {}
                  }' '            sourceComponent: LockStatus {}
                  }

                  Popout {
                      name: "succubiupdates"
                      sourceComponent: SuccubiUpdatesPopout {}
                  }

                  Popout {
                      name: "systemhealth"
                      sourceComponent: SystemHealthPopout {}
                  }'
        '' + lib.optionalString lowMemory ''

          # Low memory: one render thread for all of the shell's windows
          # (about seven: the bar, the wallpaper, and invisible ones that
          # reserve the screen's edges) instead of one each, with its own
          # GPU context. Measured on a 3.5 GiB laptop: 7 threads and about
          # 10 MB less. The usual cost, less smooth animations, doesn't
          # apply, since animations are off there (lowMemoryCaelestiaSettings
          # below). A default, so QSG_RENDER_LOOP in the environment still
          # wins.
          substituteInPlace shell.qml \
            --replace-fail '//@ pragma DefaultEnv QSG_RENDER_LOOP=threaded' '//@ pragma DefaultEnv QSG_RENDER_LOOP=basic'

          # Low memory: game mode is on, and stays on. What it turns off in
          # Hyprland is already off in the config here (home/hyprland.nix),
          # but the shell only knew by its two settings below
          # (lowMemoryCaelestiaSettings), which a shell.json that already
          # had them keeps as they were, and whatever else asks whether
          # game mode is on was told no. Now it's told yes: the daemon
          # turns game mode on when it finds it off, at the start and when
          # something turns it off (`caelestia shell gameMode disable`),
          # and applies it without the toast that says so at every login.
          substituteInPlace daemons/GameMode.qml \
            --replace-fail 'function syncState(enableDisable: bool): void {' 'function syncState(enableDisable: bool): void {
                  if (RuntimeState.gameMode)
                      root.applyGameMode();
                  else
                      RuntimeState.gameMode = true;
                  return;
          '

          # So there is nothing to switch: its toggle is left out of the
          # utilities panel, whatever the list of toggles says, and the
          # settings window loses the two switches about it (whether that
          # toggle is shown, and the toast for a change that never comes).
          substituteInPlace modules/utilities/cards/Toggles.qml \
            --replace-fail 'if (item.id === "vpn")' 'if (item.id === "gameMode")
                          return false;

                      if (item.id === "vpn")'
          substituteInPlace modules/nexus/pages/panels/UtilitiesPanel.qml \
            --replace-fail 'subtext: Tr.tr("Toggle game mode")' 'subtext: Tr.tr("Toggle game mode")
                      visible: false'
          substituteInPlace modules/nexus/pages/services/NotificationsPage.qml \
            --replace-fail 'text: Tr.tr("Game mode changes")' 'text: Tr.tr("Game mode changes")
                      visible: false'
        '';
      });

      # The module's `settings` option (shell.json) is deliberately unused —
      # see seedCaelestiaShellConfig below.

      # cli.json. The app modules add to this too: theme.enableDiscord and
      # toggles.communication (apps/vesktop.nix), theme.enableChromium
      # (apps/helium.nix).
      cli.settings = {
        theme = {
          enableTerm = true;
          enableHypr = true;
          enableFuzzel = true;
          enableBtop = true;
          enableGtk = true;
          enableQt = true;
          enableZed = false;  # Zed isn't installed
          enableSpicetify = false;  # nor is Spotify
          iconTheme = "Papirus-Dark";
          iconThemeLight = "Papirus-Light";
          iconThemeDark = "Papirus-Dark";

          postHook = lib.concatMapStringsSep " " (hook: "${hook} &") config.caelestia.postHooks;
        };

        # The dots hardcode `foot` for the floating btop scratchpad
        # (Super + sysmon key). The dots' functions.lua merges this over its
        # defaults (load_toggle_config()/merge()), so overriding `command`
        # swaps in kitty with the same class/title/fish invocation.
        toggles.sysmon.btop = {
          command = [ "kitty" "--class" "btop" "-T" "btop" "fish" "-C" "exec btop" ];
        };

        # The dots' music toggle (Super+M) starts Spotify through spicetify
        # by default, and neither is installed. Disabled, it only shows and
        # hides the music scratchpad.
        toggles.music.spotify.enable = false;
      };
    };

    # Wallpaper folder for the `caelestia` CLI and the shell's picker. Both
    # already default to this; it's set so every piece agrees explicitly.
    # Also set from Hyprland (home/hyprland.nix), since session variables
    # may not be loaded when Hyprland starts the shell.
    home.sessionVariables.CAELESTIA_WALLPAPERS_DIR = "${config.home.homeDirectory}/Pictures/Wallpapers";

    # caelestia recolours the Papirus folder icons on every scheme change,
    # but only in a writable copy of the theme — never the one in the Nix
    # store. This copies the theme into ~/.local/share/icons once, then
    # leaves it alone so papirus-folders' edits survive rebuilds.
    home.activation.seedPapirusIcons = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      dest="$HOME/.local/share/icons"
      if [ ! -d "$dest/Papirus" ]; then
        $DRY_RUN_CMD mkdir -p "$dest"
        for variant in Papirus Papirus-Dark Papirus-Light; do
          $DRY_RUN_CMD cp -r --no-preserve=mode "${pkgs.papirus-icon-theme}/share/icons/$variant" "$dest/$variant"
          $DRY_RUN_CMD chmod -R u+w "$dest/$variant"
        done
      fi
    '';

    # The shell's settings GUI writes its changes back to shell.json, so the
    # file has to be writable. The module's `settings` option would make it
    # a read-only symlink into the store, and every save (and every rebuild's
    # reload) failed with a "Failed to save config" toast. Instead, it's
    # seeded once from caelestiaShellSettings and then owned by the shell.
    #
    # Trade-off: changes to caelestiaShellSettings aren't picked up by
    # themselves — `rm ~/.config/caelestia/shell.json` and rebuild to reseed.
    home.activation.seedCaelestiaShellConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      dest="$HOME/.config/caelestia/shell.json"
      if [ ! -e "$dest" ]; then
        $DRY_RUN_CMD mkdir -p "$(dirname "$dest")"
        $DRY_RUN_CMD cp --no-preserve=mode "${caelestiaShellSettingsFile}" "$dest"
        $DRY_RUN_CMD chmod u+w "$dest"
      fi
    '';

    # The shell's GIFs (./caelestia-gifs/): linked into ~/.local/share/caelestia/gifs/
    # and wired into shell.json on every activation (existing installs didn't have
    # them in their seeded shell.json, or still point at the old ~/Pictures/GIFs path
    # from when they lived on Proton Drive). Anything else chosen in the shell's
    # settings GUI stays untouched.
    xdg.dataFile = {
      "caelestia/gifs/session.gif".source = ./caelestia-gifs/session.gif;
      "caelestia/gifs/media.gif".source = ./caelestia-gifs/media.gif;
    };

    home.activation.caelestiaShellGifs = lib.hm.dag.entryAfter [ "seedCaelestiaShellConfig" ] ''
      dest="$HOME/.config/caelestia/shell.json"
      if [ -f "$dest" ]; then
        tmp=$(mktemp "$dest.XXXXXX")
        if ${pkgs.jq}/bin/jq -c --arg dir "${shellGifsDir}" --arg legacy "${legacyShellGifsDir}" '
            def setGif(path; name; speedPath; speed):
              if getpath(path) == null or getpath(path) == "\($dir)/\(name)" or getpath(path) == "\($legacy)/\(name)" then
                setpath(path; "\($dir)/\(name)")
                | (if getpath(speedPath) == null then setpath(speedPath; speed) else . end)
              else . end;
            setGif(["paths", "sessionGif"]; "session.gif"; ["general", "sessionGifSpeed"]; 1)
            | setGif(["paths", "mediaGif"]; "media.gif"; ["general", "mediaGifSpeedAdjustment"]; 120)
          ' "$dest" > "$tmp" \
          && ! ${pkgs.jq}/bin/jq -e --slurpfile new "$tmp" '. == $new[0]' "$dest" > /dev/null; then
          $DRY_RUN_CMD mv "$tmp" "$dest"
        fi
        rm -f "$tmp"
      fi
    '';

    # bar.workspaces.showUnoccupied = false (see caelestiaShellSettings) for
    # shell.json files seeded before it was added. Only when it isn't set
    # yet, so a later choice in the shell's settings GUI stays.
    home.activation.caelestiaHideEmptyWorkspaces = lib.hm.dag.entryAfter [ "seedCaelestiaShellConfig" ] ''
      dest="$HOME/.config/caelestia/shell.json"
      if [ -f "$dest" ] && ! ${pkgs.jq}/bin/jq -e '.bar.workspaces | has("showUnoccupied")' "$dest" > /dev/null 2>&1; then
        tmp=$(mktemp "$dest.XXXXXX")
        if ${pkgs.jq}/bin/jq -c '.bar.workspaces.showUnoccupied = false' "$dest" > "$tmp"; then
          $DRY_RUN_CMD mv "$tmp" "$dest"
        fi
        rm -f "$tmp"
      fi
    '';

    # Low memory (lowMemory in the machine's variables.nix):
    #
    # - border.rounding = 0: there are no window gaps (home/hyprland.nix),
    #   so windows reach the shell's screen border and its rounded inner
    #   corners (25 px by default) cover the corners of the windows there.
    #   Square corners instead, and with them the panels that hang from
    #   the border (the patch to ContentWindow.qml above).
    # - appearance.anim.durations.scale = 0: the shell's animations off.
    #   Every duration is multiplied by it, so panels and popouts appear at
    #   once, and looping ones (loading spinners) stop instead of redrawing
    #   every frame: with the deploy icon's old pulse showing, the shell
    #   went from 11% of a core to 0% on a slow laptop. Hyprland's
    #   own animations are already off (home/hyprland.nix).
    #
    # shell.json is only seeded once, so these keys are added to the
    # existing file, each only when it isn't there: a value set later from
    # the shell's settings stays. The shell reloads the file when it
    # changes.
    home.activation.lowMemoryCaelestiaSettings = lib.mkIf lowMemory (lib.hm.dag.entryAfter [ "seedCaelestiaShellConfig" ] ''
      dest="$HOME/.config/caelestia/shell.json"
      if [ -f "$dest" ]; then
        tmp="$(mktemp "$dest.XXXXXX")"
        if ${pkgs.jq}/bin/jq -c '
            def default(path; value): if getpath(path) == null then setpath(path; value) else . end;
            default(["border", "rounding"]; 0)
            | default(["appearance", "anim", "durations", "scale"]; 0)
          ' "$dest" > "$tmp" \
          && ! ${pkgs.jq}/bin/jq -e --slurpfile new "$tmp" '. == $new[0]' "$dest" >/dev/null; then
          $DRY_RUN_CMD mv "$tmp" "$dest"
        fi
        rm -f "$tmp"
      fi
    '');

    # Low memory: GTK's animations setting off for good, as game mode
    # turns it off elsewhere (gtkAnimationsKey above): Zen and other apps
    # that follow it cut their animations, like Hyprland and the shell
    # here.
    dconf.settings = lib.mkIf lowMemory {
      "org/gnome/desktop/interface".enable-animations = false;
    };

    # The CLI only renders ~/.config/caelestia/templates on a scheme change,
    # so a new or edited template would do nothing until the next wallpaper
    # change. This renders them once per activation from the current scheme,
    # using the CLI's own apply_user_templates() — the same output as a
    # scheme change, without re-applying everything else. Runs after
    # linkGeneration, once the template symlinks are in place. Non-fatal: if
    # a CLI update moves these functions, the next scheme change still
    # renders everything.
    home.activation.renderCaelestiaTemplates = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      if [ -f "${config.xdg.stateHome}/caelestia/scheme.json" ]; then
        $DRY_RUN_CMD ${caelestiaCliPython} -c 'from caelestia.utils.scheme import get_scheme; from caelestia.utils.theme import apply_user_templates; s = get_scheme(); apply_user_templates(s.colours, s.mode)' \
          || echo "renderCaelestiaTemplates: rendering failed; templates render on the next scheme change instead" >&2
      fi
    '';

    # Thunar's style is rendered by the CLI only on a scheme change too, so
    # a fix to its template (caelestiaCli above) would wait for the next
    # wallpaper. Rendered here the same way the CLI does, into the GTK
    # folders that already have one (none when the CLI's GTK theming is
    # off).
    home.activation.renderCaelestiaThunarStyle = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      if [ -f "${config.xdg.stateHome}/caelestia/scheme.json" ]; then
        $DRY_RUN_CMD ${caelestiaCliPython} -c '
      from caelestia.utils import theme
      from caelestia.utils.scheme import get_scheme
      css = theme.gen_replace(get_scheme().colours, theme.templates_dir / "thunar.css", hash=True)
      for version in ("gtk-3.0", "gtk-4.0"):
          dest = theme.config_dir / version / "thunar.css"
          if dest.exists():
              theme.atomic_write(dest, css)
      ' || echo "renderCaelestiaThunarStyle: rendering failed; Thunar's style renders on the next scheme change instead" >&2
      fi
    '';

    home.packages = with pkgs; [
      # Theming targets. adw-gtk3 is the GTK3 theme whose named colours
      # caelestia's generated gtk.css overrides — without it there's
      # nothing for that CSS to restyle.
      adw-gtk3            # GTK3 theme restyled by caelestia's gtk.css
      papirus-icon-theme  # icon theme (theme.iconTheme above)
      papirus-folders     # recolours Papirus folders (see desktop/caelestia.nix)

      # Tools the shell and CLI call directly.
      playerctl            # media control, for the bar/OSD media widgets
      brightnessctl        # backlight control, for the brightness OSD
      grim                 # screen capture, for `caelestia screenshot` and grimblast
      slurp                # region selection for screenshots
      cliphist             # clipboard history picker
      wl-clipboard         # wl-copy/wl-paste
      libnotify            # notify-send
      app2unit             # launches toggled apps
      gpu-screen-recorder  # backs `caelestia record`
    ];
  };
}
