{ config, pkgs, lib, username, ... }:

# Input Remapper: a GUI for changing what each key or button of one
# specific input device does. Here that's mainly the Razer Tartarus Pro
# keypad. A key can become another key, a combination (e.g. Ctrl+C), a
# mouse click or scroll, or a macro. Mappings are made in the app (in the
# launcher as "Input Remapper") and saved as presets in
# ~/.config/input-remapper-2. The ones kept in this repo are copied there
# when missing (Presets, below). See docs/gaming.md.
#
# Like CrossMacro (crossmacro.nix), it works on Wayland through a root
# daemon (input-remapper.service). The daemon grabs the device and sends its
# input back out through a virtual uinput device with the mappings applied.
# Unmapped keys pass through unchanged, and everything still goes through
# the normal keyboard layout.
let
  package = config.services.input-remapper.package;

  # The keypad's name in Input Remapper (`input-remapper-control
  # --list-devices`), which is also its presets folder.
  keypad = "Razer Razer Tartarus Pro";
  # Its USB vendor and product id (`lsusb`).
  keypadUsb = { vendor = "1532"; product = "0244"; };

  # --- Presets ---
  # The presets kept in this repo. The folder mirrors the app's own presets
  # folder (<device name>/<preset name>.json), so a preset made or changed in
  # the app is kept by copying its file back here. Each one is copied into
  # place on activation only if it isn't there yet: seeded, not managed,
  # since the app saves over its presets in place and can't write to a
  # read-only store symlink. So a change made here only reaches a machine
  # that doesn't have that preset yet, or once its copy there is deleted.
  #
  # Mappings name the event device each key comes from by a hash of its name
  # and capabilities. The Tartarus is two keyboard devices (keys 01-20 on
  # one, the round button and D-pad on the other), and when a hash doesn't
  # match, the daemon falls back to any device that can send the key, which
  # can be the wrong half. The hashes only change if a kernel update changes
  # what the keypad reports; docs/gaming.md has the fix.
  presets = ./input-remapper-presets;

  # The preset each device loads at login and when plugged in. Only added
  # for devices that don't have one yet, so a choice made in the app wins.
  autoload = {
    ${keypad} = "Default";
  };

  # --- Presets per Roblox game ---
  # The preset the keypad switches to while Roblox is in a game, so the
  # emote wheel has a key: the keypad's letters stop at F, and emotes are
  # past that. Names are presets of the keypad, kept in the presets folder
  # above like any other.
  #
  # Every game gets this one: Roblox's own emote wheel is on ".", which
  # key 07 sends instead of Q.
  robloxPreset = "Roblox";
  # Games with their own emote key get their own preset, by the game's
  # universe id (docs/gaming.md says how to find it).
  robloxPresets = {
    # FLATS: emotes are on G, which key 07 sends there. It runs under two
    # universe ids; Roblox only gives the first one's name.
    "10604516070" = "Flats";
    "10778706655" = "Flats";
  };

  # Sober is one window for every Roblox game, so only its log says which
  # game is open: a "[FLog::GameJoinLoadTime]" line with the universe id on
  # every join (teleports between a game's own places included), and a
  # "returnToLuaApp" line when it goes back to Roblox's home screen. This
  # follows the log and switches the keypad's preset to match. If a Roblox
  # update changes those lines, this stops switching and the keypad just
  # keeps its usual preset.
  robloxPresetWatcher = pkgs.writeShellApplication {
    name = "input-remapper-roblox-presets";
    runtimeInputs = [ package pkgs.coreutils pkgs.gnugrep pkgs.procps ];
    text = ''
      device=${lib.escapeShellArg keypad}
      # Sober starts a new log every launch and points latest.log at it.
      log="$HOME/.var/app/org.vinegarhq.Sober/data/sober/sober_logs/latest.log"
      presets="''${XDG_CONFIG_HOME:-$HOME/.config}/input-remapper-2/presets/$device"

      preset_for() {
        case "$1" in
      ${lib.concatStrings (lib.mapAttrsToList
        (id: preset: "${id}) echo ${lib.escapeShellArg preset} ;;\n") robloxPresets)}
          *) echo ${lib.escapeShellArg robloxPreset} ;;
        esac
      }

      # The preset for the game Roblox is in, and the one this last switched
      # to. Empty is the keypad's usual one, its autoload preset.
      wanted=""
      applied=""

      apply() {
        [ "$wanted" != "$applied" ] || return 0
        if [ -z "$wanted" ]; then
          echo "Back to the usual preset"
          input-remapper-control --command autoload --device "$device" || true
        elif [ -f "$presets/$wanted.json" ]; then
          echo "Switching to preset $wanted"
          input-remapper-control --command start --device "$device" --preset "$wanted" || true
        else
          echo "Preset $wanted doesn't exist in $presets" >&2
        fi
        applied=$wanted
      }

      # Stopping the service puts the usual preset back.
      trap 'exit 0' TERM INT
      trap 'wanted=""; apply' EXIT

      # Started with Roblox already in a game, the log's earlier lines say
      # which, so it's read from the top. Nothing is switched until the lines
      # stop coming for 2 seconds, which skips over that history and over the
      # quick joins of a teleport.
      while true; do
        if IFS= read -r -t 2 line; then
          case "$line" in
            *"[FLog::SingleSurfaceApp] returnToLuaApp:"*)
              wanted=""
              ;;
            *"[FLog::GameJoinLoadTime]"*universeid:*)
              id=''${line##*universeid:}
              wanted=$(preset_for "''${id%%[!0-9]*}")
              ;;
          esac
        else
          # Above 128 is read's timeout; anything else is the log reader dying.
          [ $? -gt 128 ] || exit 1
          # Closing Roblox while in a game leaves no line in the log.
          if [ -n "$wanted" ] && ! pgrep -x sober >/dev/null; then
            wanted=""
          fi
          apply
        fi
      done < <(tail -F -n +1 "$log" 2>/dev/null \
        | grep -a --line-buffered -F -e "[FLog::GameJoinLoadTime]" -e "[FLog::SingleSurfaceApp] returnToLuaApp:")
    '';
  };

  # --- The keypad's own keys, hidden from the desktop ---
  # A udev rule (added to the Hotplug ones below) that makes libinput, and
  # so Hyprland, ignore the keypad's two real keyboard devices. Only what
  # Input Remapper sends out for them is seen. The daemon and OpenRazer read
  # the devices directly, so neither is affected, and the scroll wheel is a
  # third, mouse device the rule doesn't match.
  #
  # Without it, a preset swap could leave a key held down for good. The
  # daemon swaps presets by stopping one injector and starting another, and
  # in between the keypad is ungrabbed for up to a few hundred ms. A key
  # pressed then reached Hyprland with its factory meaning (W, or Alt for
  # the round button), and its release went only to the new injector.
  # Hyprland merges held keys and modifiers across keyboards, so that one
  # never-released W made it drop W from every keyboard, and a never-released
  # Alt turned every Super shortcut into Super+Alt, until the keypad was
  # replugged. The swaps for Roblox games (below) made that easy to hit.
  #
  # The price: with no preset running (the daemon down, say), the keypad's
  # keys do nothing instead of sending their factory keys.
  keypadRawIgnored = ''ACTION!="remove", SUBSYSTEM=="input", KERNEL=="event*", DEVPATH!="/devices/virtual/*", ENV{ID_VENDOR_ID}=="${keypadUsb.vendor}", ENV{ID_MODEL_ID}=="${keypadUsb.product}", ENV{ID_INPUT_KEYBOARD}=="1", ENV{LIBINPUT_IGNORE_DEVICE}="1"'';

  # A first config.json. Without one, the app takes its presets for
  # version 0.0.0 ones and runs every old-format migration over them, which
  # rewrites these. Stating the installed version skips that.
  initialConfig = pkgs.writeText "input-remapper-config.json"
    (builtins.toJSON { version = package.version; autoload = { }; });
in
{
  # The app, its daemon, D-Bus and polkit policy.
  services.input-remapper.enable = true;

  home-manager.users.${username} = { config, lib, ... }: {
    # --- Loading presets at login ---
    # Presets marked "Autoload" in the app are applied by
    # `input-remapper-control --command autoload`, and it has to run as the
    # user: that's how the daemon learns whose config to read. Other desktops
    # run it from an XDG autostart entry, but nothing runs those here (greetd
    # execs Hyprland directly, desktop/session.nix), so it's a user service
    # instead. At login the daemon may still be starting, and the command
    # fails (exit 5) until it answers, hence the retries.
    systemd.user.services.input-remapper-autoload = {
      Unit = {
        Description = "Load input-remapper's autoload presets";
        # Up to 10 tries, then give up instead of retrying forever.
        StartLimitIntervalSec = 60;
        StartLimitBurst = 10;
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${package}/bin/input-remapper-control --command autoload";
        Restart = "on-failure";
        RestartSec = 3;
      };
      Install.WantedBy = [ "default.target" ];
    };

    # --- Presets per Roblox game ---
    # Switches the keypad's preset while Roblox is in a game, and by which
    # game (see robloxPreset and robloxPresets). Always running: it waits
    # for Sober's log to show up.
    systemd.user.services.input-remapper-roblox-presets = {
      Unit.Description = "Switch the keypad's Input Remapper preset by Roblox game";
      Service = {
        ExecStart = "${robloxPresetWatcher}/bin/input-remapper-roblox-presets";
        Restart = "on-failure";
        RestartSec = 5;
      };
      Install.WantedBy = [ "default.target" ];
    };

    # Seeds the presets and autoload entries in the let block (see Presets).
    # Activation runs at boot, before login, so they're in place when the
    # service above applies them. config.json is only rewritten when an
    # autoload entry is actually missing.
    home.activation.seedInputRemapperPresets = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      dir="${config.xdg.configHome}/input-remapper-2"
      $DRY_RUN_CMD mkdir -p "$dir/presets"
      $DRY_RUN_CMD cp -r --update=none --no-preserve=mode ${presets}/. "$dir/presets/"

      cfg="$dir/config.json"
      [ -s "$cfg" ] || $DRY_RUN_CMD cp --no-preserve=mode ${initialConfig} "$cfg"
      # --indent 4: the app's own formatting, so an unchanged file compares equal.
      ${pkgs.jq}/bin/jq --indent 4 --argjson autoload ${lib.escapeShellArg (builtins.toJSON autoload)} \
        '.autoload = $autoload + (.autoload // {})' "$cfg" > "$cfg.tmp"
      if ${pkgs.diffutils}/bin/cmp -s "$cfg.tmp" "$cfg"; then
        rm "$cfg.tmp"
      else
        $DRY_RUN_CMD mv "$cfg.tmp" "$cfg"
      fi
    '';
  };

  # --- Hotplug ---
  # Re-applies a device's preset when it's plugged back in; otherwise a
  # replugged keypad would stay unmapped until the next login. The daemon
  # already knows the user's config by then (from the login service above),
  # so this can run as root from udev.
  #
  # Not upstream's own rule (services.input-remapper.enableUdevRules):
  # that one fires for every new input device, virtual ones too. udev holds
  # a new device back from Hyprland until its RUN commands finish, and this
  # one takes ~0.3-0.5s. CrossMacro creates a fresh virtual keyboard for
  # every `crossmacro run` and waits only 500ms for Hyprland to pick it up
  # (the Roblox anti-AFK loop), so the delay could make those key presses
  # go nowhere. This version skips virtual (uinput) devices. That also
  # covers input-remapper's own output devices, which upstream skips too.
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="input", KERNEL=="event*", DEVPATH!="/devices/virtual/*", ENV{ID_PATH}!="platform-sound", RUN+="${package}/bin/input-remapper-control --command autoload --device $env{DEVNAME}"
    ${keypadRawIgnored}
  '';

  # The rest of upstream's udev rules, which is safe to take as-is: it tags
  # input-remapper's output devices as USB, so a remapped mouse keeps its
  # hwdb properties (DPI) and its pointer doesn't feel different.
  services.udev.packages = [
    (pkgs.runCommand "input-remapper-forwarded-udev-rules" { } ''
      install -Dm644 -t $out/lib/udev/rules.d \
        ${package}/etc/udev/rules.d/69-input-remapper-forwarded.rules
    '')
  ];
}
