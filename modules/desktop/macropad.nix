{ pkgs, lib, username, ... }:

# The macro pad: a 12-key, 2-knob "mini keyboard" (USB 514c:8850) with three
# profiles, switched on the pad itself. See docs/macropad.md.
#
# The pad can only type keys. So it's set up in two halves:
#
#  - The pad sends a key combination nothing else uses, a different one for
#    every key and knob on every profile (Layout, below). That's written to
#    the pad once, with `macropad flash`.
#  - Hyprland binds turn each combination into what the control does:
#    start an app, play a sound in the Windows VM, change the volume
#    (Profiles, right below). Changing what a control does is an edit here
#    and a rebuild; the pad isn't touched.
#
# The pad's own settings (the combinations, the per-key lighting) are
# changed with the "Macro Pad" app or the `macropad` command
# (macropad/package.nix).
let
  # --- Profiles: what each control does ---
  #
  # Three profiles of twelve keys, in reading order as the pad sits on the
  # desk (three per row, top row first), and two knobs that each turn left,
  # turn right and press. `null` leaves a control doing nothing.
  #
  # A profile's `light` is the colour its keys are lit in: white, red,
  # orange, yellow, green, cyan, blue or purple, which is all the pad's
  # firmware knows. Without one, `macropad flash` leaves that profile's
  # lighting as it is.

  # Run a command.
  exec = command: { lua = "hl.dsp.exec_cmd(${builtins.toJSON command})"; };
  # A Hyprland dispatcher, written in Lua.
  dispatch = lua: { inherit lua; };
  # One of caelestia-shell's shortcuts (media, launcher, lock, ...).
  shell = name: dispatch "hl.dsp.global(${builtins.toJSON "caelestia:${name}"})";
  # Focus the app's window if it has one, start the app if not. `window` is
  # a Hyprland window selector; a class has to match in full, and (?i)
  # ignores case. `hyprctl clients` shows an open window's class.
  app = window: command: dispatch "app(${builtins.toJSON window}, ${builtins.toJSON command})";
  # Start an app by its launcher entry (the .desktop file's name).
  launch = desktopId: "${pkgs.gtk3}/bin/gtk-launch ${desktopId}";
  # Also works on the lock screen.
  onLockScreen = action: action // { locked = true; };

  # How much one click of a knob changes a volume, in percent.
  volumeStep = 2;

  # Speakers/headphones: turning also unmutes, like the keyboard's volume
  # keys.
  volumeKnob = {
    left = onLockScreen (exec "wpctl set-mute @DEFAULT_AUDIO_SINK@ 0; wpctl set-volume @DEFAULT_AUDIO_SINK@ ${toString volumeStep}%-");
    press = onLockScreen (exec "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle");
    right = onLockScreen (exec "wpctl set-mute @DEFAULT_AUDIO_SINK@ 0; wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ ${toString volumeStep}%+");
  };

  # The microphone others hear: with the VM's virtual mic as the default
  # input (virtualisation/audio-routing.nix), that's the changed voice and
  # the soundboard together. Turning doesn't unmute.
  micKnob = {
    left = exec "wpctl set-volume @DEFAULT_AUDIO_SOURCE@ ${toString volumeStep}%-";
    press = exec "wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle";
    right = exec "wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SOURCE@ ${toString volumeStep}%+";
  };

  # The Windows VM (virtualisation/windows-vm.nix).
  vmName = "dubbingai-win10";

  # The sink the VM's audio plays into (virtualisation/audio-routing.nix).
  vmSink = "dubbingai_sink";

  # Presses Ctrl+Alt+<letter> on the VM's own keyboard, which works whether
  # or not its window is focused or even open. Dubbing AI plays the sound,
  # or does the action, that has that combination as its keybind
  # (docs/macropad.md). `virsh` comes from the VM module; without it, or
  # with the VM off, the control only shows a notification.
  #
  # Letters, because Dubbing AI's keybind recorder only takes a modifier
  # with a letter or digit: it ignores keys like End or F13, and records
  # F1 as "P". And held for 200 ms, because it misses shorter presses while
  # recording (playing works with less).
  #
  # A sound key also lets the sound be heard here, which it otherwise
  # isn't: everything the VM plays goes into the virtual microphone. See
  # macropad/vm-key.py.
  vmKey = pkgs.writeShellScript "macropad-vm-key" ''
    exec ${pkgs.python3}/bin/python3 ${./macropad/vm-key.py} \
      --vm ${vmName} --sink ${vmSink} --hold 200 \
      --pw-loopback ${pkgs.pipewire}/bin/pw-loopback \
      --notify-send ${pkgs.libnotify}/bin/notify-send \
      "$@"
  '';

  # Sound key N is Ctrl+Alt+A for 1 up to Ctrl+Alt+L for 12.
  sounds = map (letter: exec "${vmKey} sound ${letter}") [ "A" "B" "C" "D" "E" "F" "G" "H" "I" "J" "K" "L" ];
  # Dubbing AI's "Parar sons" keybind (Settings, Teclas de Atalho).
  stopSounds = exec "${vmKey} stop S";

  # Starts the VM if it's off, and opens its screen.
  windowsVm = app "title:^${vmName} on .*" (
    "virsh -c qemu:///system start ${vmName} >/dev/null 2>&1; "
    + "virt-manager --connect qemu:///system --show-domain-console ${vmName}"
  );

  profiles = [
    {
      name = "soundboard";
      # The Tartarus's colour (255 85 0 in Polychromatic), as near as the
      # pad's palette gets.
      light = "orange";
      keys = sounds;
      knob1 = volumeKnob;
      # Microphone volume; press to cut off whatever sound is playing.
      knob2 = micKnob // { press = stopSounds; };
    }

    {
      name = "apps";
      light = "white";
      keys = [
        (app "class:^(vesktop)$" (launch "vesktop"))
        (app "class:(?i)^(beeper.*)$" (launch "beepertexts"))
        (app "class:^(zen-beta)$" (launch "zen-beta"))

        (app "class:^(codium)$" (launch "codium"))
        windowsVm
        (app "class:^(steam)$" (launch "steam"))

        (app "class:^(kitty)$" (launch "kitty"))
        (app "class:(?i)^(thunar)$" (launch "thunar"))
        (app "class:(?i)^(.*spotube.*)$" (launch "org.spotube.spotube"))

        (app "class:^(org.vinegarhq.Sober)$" (launch "org.vinegarhq.Sober"))
        (app "class:^(Niflheim)$" (launch "niflheim"))
        (app "class:(?i)^(.*zapzap.*)$" (launch "com.rtosta.zapzap"))
      ];
      knob1 = volumeKnob;
      # Through the workspaces; press for the app launcher.
      knob2 = {
        left = dispatch ''hl.dsp.focus({ workspace = "-1" })'';
        press = shell "launcher";
        right = dispatch ''hl.dsp.focus({ workspace = "+1" })'';
      };
    }

    {
      name = "desktop";
      keys = [
        (onLockScreen (shell "mediaPrev"))
        (onLockScreen (shell "mediaToggle"))
        (onLockScreen (shell "mediaNext"))

        # The same scripts as Print and Shift+Print (home/hyprland.nix).
        (exec "$HOME/.local/bin/screenshot-region.sh")
        (exec "$HOME/.local/bin/screenshot-full.sh")
        (exec "caelestia record")

        (exec "pkill fuzzel || caelestia clipboard")
        (exec "pkill fuzzel || caelestia emoji -p")
        (exec "hyprpicker -a")

        micKnob.press
        (dispatch ''hl.dsp.window.fullscreen({ mode = "fullscreen" })'')
        (shell "lock")
      ];
      knob1 = volumeKnob;
      # Monitor brightness; press for the session menu (lock, log out,
      # shut down).
      knob2 = {
        left = shell "brightnessDown";
        press = shell "session";
        right = shell "brightnessUp";
      };
    }
  ];

  # --- Layout: what the pad sends ---
  #
  # Each profile holds down its own modifiers, and each control presses its
  # own key with them: F13-F24 for the keys, six keys of Japanese and Korean
  # keyboards for the knobs. No real keyboard here has any of those keys,
  # and they do nothing when no bind catches them (another computer, a
  # broken Hyprland config).
  #
  # Only Ctrl and Shift, deliberately. The focused app still sees the
  # modifiers go down and up, and a lone Alt opens the menu bar in Zen and
  # VSCodium, a lone Super the launcher, and Ctrl+Alt makes virt-manager
  # let go of the VM's keyboard.
  profileModifiers = [ [ "ctrl" ] [ "shift" ] [ "ctrl" "shift" ] ];

  # Which of the pad's own key numbers ("slots") each key is, in the same
  # reading order as the profiles. This is the pad standing upright, knobs
  # at the top: slot 1 is the bottom-left key, counting up each column. If
  # keys ever answer in the wrong places, `macropad watch` shows which
  # control sends what.
  slotByPosition = [ 4 8 12 3 7 11 2 6 10 1 5 9 ];

  # `key` is the name in the pad's own tools, `code` the same key as
  # Hyprland sees it (its Linux key code plus 8, as `code:N` in a bind).
  keyControls = lib.imap0 (index: slot: {
    inherit slot;
    label = "key ${toString (index + 1)}";
    key = "f${toString (13 + index)}";
    code = 191 + index;
  }) slotByPosition;

  # A knob's three slots are fixed by the firmware: left, press, right,
  # starting at 16.
  knobControls = [
    { slot = 16; label = "knob 1 left"; key = "intl1"; code = 97; }
    { slot = 17; label = "knob 1 press"; key = "intl2"; code = 101; }
    { slot = 18; label = "knob 1 right"; key = "intl3"; code = 132; }
    { slot = 19; label = "knob 2 left"; key = "intl4"; code = 100; }
    { slot = 20; label = "knob 2 press"; key = "intl5"; code = 102; }
    { slot = 21; label = "knob 2 right"; key = "lang1"; code = 130; }
  ];

  controls = keyControls ++ knobControls;

  # One entry per control per profile: what it sends and what that does.
  bindings = lib.concatLists (lib.imap0 (index: profile:
    assert lib.assertMsg (builtins.length profile.keys == 12)
      "macropad: profile ${toString (index + 1)} (${profile.name}) has ${toString (builtins.length profile.keys)} keys, the pad has 12";
    lib.zipListsWith (control: action: {
      inherit control action;
      profile = index + 1;
      profileName = profile.name;
      modifiers = builtins.elemAt profileModifiers index;
    }) controls (profile.keys ++ (with profile; [
      knob1.left knob1.press knob1.right
      knob2.left knob2.press knob2.right
    ]))
  ) profiles);

  # The combination as the pad's tools write it ("ctrl-shift-f13") and as a
  # Hyprland bind ("CTRL + SHIFT + code:191").
  padCombination = binding: lib.concatStringsSep "-" (binding.modifiers ++ [ binding.control.key ]);
  hyprCombination = binding: lib.concatStringsSep " + " (
    map lib.toUpper binding.modifiers ++ [ "code:${toString binding.control.code}" ]
  );

  # The layout as a backup of the configurator app: `macropad flash` writes
  # it to the pad, and the app lists it under "Perfiles" as "SuccubiShell layout".
  # `labels` is for `macropad watch`, to name the control that sent
  # something.
  layout = pkgs.writeText "macropad-layout.json" (builtins.toJSON {
    name = "SuccubiShell layout";
    saved = "desktop/macropad.nix";
    layers = lib.genAttrs [ "1" "2" "3" ] (layer: lib.listToAttrs (map
      (binding: lib.nameValuePair (toString binding.control.slot) (padCombination binding))
      (lib.filter (binding: toString binding.profile == layer) bindings)));
    labels = lib.listToAttrs (map
      (binding: lib.nameValuePair (padCombination binding)
        "profile ${toString binding.profile} (${binding.profileName}), ${binding.control.label}")
      bindings);
    lighting = lib.listToAttrs (lib.concatLists (lib.imap1 (number: profile:
      lib.optional (profile ? light) (lib.nameValuePair (toString number) {
        colour = profile.light;
        effect = "on";
      })
    ) profiles));
  });

  bindLines = lib.concatMapStrings (binding: lib.optionalString (binding.action != null) (
    "  bind(${builtins.toJSON (hyprCombination binding)}, ${binding.action.lua}"
    + lib.optionalString (binding.action.locked or false) ", true"
    + ") -- ${binding.profileName}: ${binding.control.label}\n"
  )) bindings;

  configurator = pkgs.callPackage ./macropad/package.nix { inherit slotByPosition; };
in
{
  # Lets the logged-in user open the pad's two HID nodes: the one the tools
  # program it through, and the one `macropad watch` reads its key presses
  # from. Without this they're root-only.
  #
  # As a rules file of its own, not services.udev.extraRules: that ends up
  # in 99-local.rules, and the uaccess tag is only acted on by a rule that
  # runs before 73-seat-late.rules.
  services.udev.packages = [
    (pkgs.writeTextFile {
      name = "macropad-udev-rules";
      destination = "/lib/udev/rules.d/60-macropad.rules";
      text = ''
        KERNEL=="hidraw*", SUBSYSTEMS=="usb", ATTRS{idVendor}=="514c", ATTRS{idProduct}=="8850", TAG+="uaccess"
      '';
    })
  ];

  home-manager.users.${username} = {
    # The "Macro Pad" app and the `macropad` command.
    home.packages = [ configurator ];

    # Where the app keeps its backups, so the layout shows up among them
    # and `macropad flash` finds it. Always this config's current one.
    xdg.configFile."macropad-configurador/backups/nixos.json".source = layout;

    # Appended to home/hyprland.nix's hypr-user.lua (`text` merges as lines).
    xdg.configFile."caelestia/hypr-user.lua".text = lib.mkAfter ''

      -- Macro pad (desktop/macropad.nix): one bind per key and knob per
      -- profile. `device` limits them to the pad, so the same keys from
      -- another keyboard do nothing here, and `dont_inhibit` keeps them
      -- working while a window holds the keyboard, as the VM's screen does.
      do
        local function bind(keys, action, locked)
          hl.bind(keys, action, {
            device = { list = { "usb-composite-device-keyboard" } },
            dont_inhibit = true,
            locked = locked,
          })
        end

        -- Focus the app's window if it has one, start the app if not.
        local function app(window, command)
          return function()
            local open = hl.get_window(window)
            if open then
              hl.dispatch(hl.dsp.focus({ window = "address:" .. open.address }))
            else
              hl.dispatch(hl.dsp.exec_cmd(command))
            end
          end
        end

      ${bindLines}end
    '';
  };
}
