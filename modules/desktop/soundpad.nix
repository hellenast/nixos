{ pkgs, username, ... }:

# PipeWire Soundpad (PWSP), a soundboard: plays sound files into a virtual
# microphone ("PWSP Virtual Mic") and on the speakers at the same time,
# with a volume for each. See docs/soundpad.md.
#
# Three programs (soundpad/package.nix):
#  - `pwsp-daemon` does the playing and owns the virtual microphone. It
#    runs for the whole session, below.
#  - `pwsp-gui`, "PWSP (Soundpad)" in the launcher, is the window: the
#    folders of sounds, the volumes, which real microphone is mixed in.
#  - `pwsp-cli` does the same from a command, which is what a key bind
#    runs: `pwsp-cli action play <file>`, `pwsp-cli action stop`.
#
# It's separate from the Windows VM's soundboard (desktop/macropad.nix,
# virtualisation/audio-routing.nix) and doesn't touch it: the virtual
# microphone is one more input, and the default input stays what it was.
let
  pwsp = pkgs.callPackage ./soundpad/package.nix { };
in
{
  home-manager.users.${username}.home.packages = [ pwsp ];

  # The daemon, as upstream's own unit runs it (their file starts
  # /usr/bin/pwsp-daemon, which isn't there on NixOS). While it's stopped
  # the virtual microphone doesn't exist, and the window and `pwsp-cli`
  # wait for it.
  #
  # After WirePlumber as well as PipeWire: the daemon connects its player
  # to the virtual microphone and the speakers by itself, and looks for
  # the speakers among the devices WirePlumber has brought up.
  #
  # The user isn't in the `input` group, so the daemon's own global hotkeys
  # (the window's Hotkeys page) do nothing, and it says so once at start.
  # That group would let every program of the user's read all keyboards.
  # Key binds go through Hyprland and `pwsp-cli` instead.
  systemd.user.services.pwsp-daemon = {
    description = "PipeWire Soundpad daemon";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    requires = [ "pipewire.service" ];
    after = [ "pipewire.service" "wireplumber.service" ];

    serviceConfig = {
      ExecStart = "${pwsp}/bin/pwsp-daemon";
      Restart = "on-failure";
      RestartSec = 3;
    };
  };
}
