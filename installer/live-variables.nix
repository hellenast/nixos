# The install stick's live session as a machine (installer/live.nix): what a
# hosts/<name>/variables.nix says, for a system that runs on whatever it's
# booted on. Not in hosts/: nothing is ever installed from it.
{
  hostname = "succubios-live";

  # NixOS's installer profile has this user, with no password and sudo
  # without one; the session logs in as it. installer/build-for.sh logs in
  # as it too.
  username = "nixos";
  userDescription = "SuccubiOS live session";
  timeZone = "UTC";
  defaultLocale = "en_US.UTF-8";
  sshAuthorizedKeys = [ ];
  sshHostKey = null;

  # --- Hardware ---
  # A laptop, for what that adds to the shell (the battery icon, the
  # brightness controls): on a desktop they show nothing. live.nix takes
  # back what a laptop does that an install must not: sleeping.
  isLaptop = true;
  vendor = "";
  cpu = "amd";
  # Mesa's drivers for both, each loading only on its own hardware. Not
  # NVIDIA's own: the live session runs those cards on the kernel's
  # nouveau driver, and the installed system gets the real one.
  gpus = [ "amd" "intel" ];
  gpuBusIds = { };
  # Nothing is partitioned from this configuration (live.nix).
  disk = "/dev/null";

  # --- Keyboard ---
  # US to start with; the install window changes it for the session.
  consoleKeyMap = "us";
  keyboardLayout = "us";
  keyboardVariant = "";
  keyboardModel = "";

  # Whatever is connected, at its preferred mode (the dots' catch-all rule).
  monitors = [ ];

  # live.nix puts it in ~/Pictures/Wallpapers.
  defaultWallpaper = "succubios.png";

  disabledModules = [ ];
}
