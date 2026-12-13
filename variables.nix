{
  # Settings shared by every machine. What differs between them (laptop or
  # not, GPUs, disk, keyboard, monitors, modules left out) is in each one's
  # hosts/<name>/variables.nix, which can also override anything here; its
  # hostname is the folder's name. flake.nix merges the two and threads the
  # result into every module as specialArgs — see docs/machines.md.

  # --- Identity ---
  # Login username and its human-readable description
  # (users.users.*.description).
  username = "hyena";
  userDescription = "Hyena";

  # --- Time / locale ---
  # See `timedatectl list-timezones` for valid timeZone values, and
  # `localectl list-locales` for defaultLocale.
  timeZone = "America/Sao_Paulo";
  defaultLocale = "en_US.UTF-8";

  # --- Appearance ---
  # Cursor theme, applied both via home-manager (GTK/X11, modules/home/default.nix)
  # and natively in Hyprland (modules/home/hyprland.nix). Must be a theme
  # pkgs.bibata-cursors provides — or swap the package too for another theme.
  cursorTheme = "Bibata-Modern-Ice";
  cursorSize = 24;
  # The wallpaper a fresh install starts with, so it has a colour scheme
  # from the first login: a file in the Proton Drive wallpapers folder,
  # which every deploy brings into ~/Pictures/Wallpapers (wallpapers-sync,
  # modules/system/backup.nix). Once a wallpaper has been chosen in the
  # shell, this changes nothing.
  defaultWallpaper = "W2.jpg";

  # --- SSH ---
  # Public keys that may log in to this machine over SSH, as the user and as
  # root (system/ssh.nix): the desktop's, which is the master machine. The
  # desktop's own variables.nix empties this, so nothing logs in to it. The
  # contents of the desktop's ~/.ssh/id_ed25519.pub; the same key is in
  # server/variables.nix and pi/variables.nix.
  sshAuthorizedKeys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGeUQOthXZXxpWrYU3YEvR/iqO2MZeP3RT3IymS8XZj2 hyena@hyena"
  ];

  # --- Low memory ---
  # For a machine with little RAM (hyena-lt-intel's 3.5 GiB): a bigger zram
  # and earlyoom stepping in sooner (system/memory.nix), and Hyprland as the shell's game mode sets it: no
  # animations, blur, shadows, gaps or rounding, and near-opaque windows
  # since there's no blur behind them (home/hyprland.nix). Off
  # unless the machine turns it on in its own variables.nix.
  lowMemory = false;

  # --- Shared Claude memory ---
  # The machine in hosts/ that runs the ai-memory server every machine's
  # Claude Code shares its memory through (apps/ai-memory.nix,
  # docs/ai-memory.md); the others reach it as <name>.local on the home
  # network. It has to be one that's on whenever the others are used.
  aiMemoryServer = "hyena";

  # --- Environments ---
  # Work kept apart from everything else: each name is an environment, with
  # the folders (under the home folder, and everything inside them) that
  # belong to it. Inside those folders, and only there, its own tokens, npm
  # registries, Claude account, Azure sign-in and Kubernetes clusters are
  # the ones in use; outside, none of them are. See docs/environments.md.
  # None by default: a machine that has one sets it in its own
  # variables.nix, for example
  #   environments.company-a.folders = [ "projects/company-a" ];
  environments = { };
}
