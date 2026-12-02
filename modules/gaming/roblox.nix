{ pkgs, username, ... }:

# Roblox through Sober, which runs the Android build of Roblox natively on
# Linux. Installed through desktop/flatpak.nix; Sober is also why Flatpaks
# update daily and on every boot there (it won't launch on a stale build).
let
  # --- Frame rate cap ---
  # Roblox caps at 60 FPS unless told otherwise, and its own "Maximum Frame
  # Rate" setting only offers 60, 120, 144 and 240. This is the cap used
  # while that setting is on Default: the main monitor's refresh rate.
  fpsCap = 165;

  # Where Roblox saves its in-game settings, relative to the home folder.
  # The cap is FramerateCap in there, -1 meaning Default. (The FPS fast flag,
  # DFIntTaskSchedulerTargetFps in Sober's config.json, stopped working with
  # Roblox's fast flag whitelist; this is the way left, from Sober issue
  # #800.)
  settingsFile = ".var/app/org.vinegarhq.Sober/data/sober/appData/GlobalBasicSettings_13.xml";

  # Roblox reads the file when it starts and writes it back when a setting
  # changes and when it closes, so the file can't be a managed one. This
  # only swaps the Default for fpsCap, leaving a rate picked in Roblox's
  # settings alone.
  applyFpsCap = pkgs.writeShellScript "roblox-fps-cap" ''
    file="$HOME/${settingsFile}"
    if ${pkgs.gnugrep}/bin/grep -qs '<int name="FramerateCap">-1</int>' "$file"; then
      ${pkgs.gnused}/bin/sed -i \
        's|<int name="FramerateCap">-1</int>|<int name="FramerateCap">${toString fpsCap}</int>|' \
        "$file"
    fi
  '';
in
{
  services.flatpak.packages = [
    "org.vinegarhq.Sober"
  ];

  services.flatpak.overrides = {
    "org.vinegarhq.Sober" = {
      Context = {
        # Raw input device access, e.g. for game controllers.
        devices = [ "input" ];
        # The PipeWire socket, so Sober's audio (SDL3, built with only its
        # PipeWire and ALSA backends) talks to PipeWire directly. Flathub's
        # Sober only gets the PulseAudio socket, so SDL fell back to ALSA,
        # which inside the Flatpak goes through ALSA's PulseAudio plugin and
        # then pipewire-pulse. Over that path the voice-chat mic chopped and
        # cut out for other players, while the same DubbingAI voice was
        # clean in Discord (Sober issue #1703 is the same symptom and fix).
        filesystems = [ "xdg-run/pipewire-0" ];
      };
      Environment = {
        # Use the PipeWire backend, falling back to ALSA if it ever fails to
        # start, so a broken PipeWire connection can't silence the game.
        SDL_AUDIO_DRIVER = "pipewire,alsa";
      };
    };
  };

  home-manager.users.${username} = {
    # Runs applyFpsCap every time Roblox saves its settings, so the cap is
    # back in place before the next launch, and once at login for a file
    # that was already there. Roblox only picks it up when it starts.
    systemd.user.paths.roblox-fps-cap = {
      Unit.Description = "Watch Roblox's settings file for the frame rate cap";
      Path.PathChanged = "%h/${settingsFile}";
      Install.WantedBy = [ "paths.target" ];
    };

    systemd.user.services.roblox-fps-cap = {
      Unit.Description = "Set Roblox's default frame rate cap to ${toString fpsCap} FPS";
      Service = {
        Type = "oneshot";
        ExecStart = "${applyFpsCap}";
      };
      Install.WantedBy = [ "default.target" ];
    };
  };
}
