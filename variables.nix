{
  # SuccubiOS's defaults: what a machine gets unless its config repo says
  # otherwise. A config repo (flake.nix's machinesOf; templates/config has
  # its skeleton) can set any of these for all its machines, in a
  # variables.nix and a user.json of its own, and for one machine in that
  # machine's hosts/<name>/variables.nix and user.json, which also hold
  # what only a machine can say: laptop or not, GPUs, disk, keyboard,
  # monitors, modules left out (hosts/example here has them all). The
  # machine's hostname is its folder's name. flake.nix merges them, the
  # machine's last, and threads the result into every module as
  # specialArgs. See docs/machines.md.

  # --- Who uses the machine ---
  # The five settings a user.json holds: JSON rather than Nix, so that a
  # tool can write it (the installer, and `succubi-settings`,
  # modules/system/settings.nix). These are what's used where no
  # user.json says.
  # - username: the login name. Chosen when installing; changing it on an
  #   installed machine would leave the home folder and everything in it
  #   behind under the old name.
  # - userDescription: the name shown for it (users.users.*.description).
  # - timeZone: as `timedatectl list-timezones` lists them.
  # - defaultLocale: the language and formats, as `localectl list-locales`
  #   lists them.
  # - sshAuthorizedKeys: public keys that may log in to the machine over
  #   SSH, as the user and as root (system/ssh.nix): the contents of an
  #   ~/.ssh/id_ed25519.pub, say. Empty: no SSH server.
  username = "user";
  userDescription = "User";
  timeZone = "UTC";
  defaultLocale = "en_US.UTF-8";
  sshAuthorizedKeys = [ ];

  # --- Appearance ---
  # Cursor theme, applied both via home-manager (GTK/X11, modules/home/default.nix)
  # and natively in Hyprland (modules/home/hyprland.nix). Must be a theme
  # pkgs.bibata-cursors provides — or swap the package too for another theme.
  cursorTheme = "Bibata-Modern-Ice";
  cursorSize = 24;
  # The wallpaper a fresh install starts with, so it has a colour scheme
  # from the first login: a file in the Proton Drive wallpapers folder,
  # which every deploy brings into ~/Pictures/Wallpapers (drive-sync,
  # modules/system/backup.nix). Once a wallpaper has been chosen in the
  # shell, this changes nothing.
  defaultWallpaper = "W2.jpg";

  # --- Low memory ---
  # For a machine with little RAM (4 GiB or so): a bigger zram
  # and earlyoom stepping in sooner (system/memory.nix), and Hyprland as the shell's game mode sets it: no
  # animations, blur, shadows, gaps or rounding, and near-opaque windows
  # since there's no blur behind them (home/hyprland.nix). Off
  # unless the machine turns it on in its own variables.nix.
  lowMemory = false;

  # --- Working on the OS ---
  # A checkout of SuccubiOS on the machine, for a config repo's machines
  # (flake.nix's machinesOf): `deploy` builds the OS from it, with what's
  # committed there and what isn't, instead of the commit the config
  # repo's flake.lock pins, and the bar counts what isn't deployed in it
  # (system/nix.nix). "~/succubi-os", say. "" on a machine nobody works on
  # the OS from, which is nearly all of them.
  osCheckout = "";

  # --- Backups ---
  # More folders for the nightly backup (system/backup.nix, docs/backups.md)
  # besides the home folder and the age key: a service's data in /var/lib,
  # say. Ones that don't exist on a machine are skipped.
  backupPaths = [ ];

  # --- Browser ---
  # The spaces Zen starts with, in sidebar order, each with a container of
  # the same name (its own cookies and logins) and its essentials, the
  # sites pinned at the top (home/apps/zen.nix has how they're written
  # into the profile, and what `id` is for: `uuidgen` gives a new one). A
  # config repo's variables.nix that sets this replaces the whole list.
  zenSpaces = [
    {
      name = "Personal";
      icon = "🤓";
      id = "882023e4-51d8-4b14-9efe-db286bd2bee8";
      container = { color = "yellow"; icon = "fingerprint"; };
      essentials = [
        "https://mail.proton.me/"
      ];
    }
    {
      name = "Work";
      icon = "💼";
      id = "cf3debfd-b1df-4f2b-8f36-b3c5d04ad331";
      container = { color = "violet"; icon = "briefcase"; };
      essentials = [
        "https://mail.google.com/mail/u/0/"
        "https://calendar.google.com/calendar/u/0/r"
        "https://chat.google.com/app/home"
        "https://outlook.cloud.microsoft/mail/"
        "https://outlook.cloud.microsoft/calendar/view/workweek"
        "https://teams.cloud.microsoft/"
      ];
    }
  ];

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
