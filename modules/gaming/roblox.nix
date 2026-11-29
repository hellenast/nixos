{ ... }:

# Roblox through Sober, which runs the Android build of Roblox natively on
# Linux. Installed through desktop/flatpak.nix; Sober is also why Flatpaks
# update daily and on every boot there (it won't launch on a stale build).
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
}
