# example-laptop-intel: nobody's machine, a laptop with an Intel processor
# and graphics and little memory. With hosts/example and
# hosts/example-laptop-nvidia, what the install stick and the tests are
# built from: between them they cover AMD and Intel, NVIDIA, laptops and
# desktops. A new machine starts from hosts/example, whatever it is.
{
  # --- Hardware ---
  # Laptop features: battery, brightness, lid, suspend.
  isLaptop = true;
  # The machine's maker, for its own platform controls: "asus" turns on
  # asusd (fan profiles, battery charge limit; system/power.nix). "" for
  # none.
  vendor = "asus";
  # "amd" or "intel".
  cpu = "intel";
  # Every GPU vendor in the machine: "amd", "intel" and/or "nvidia".
  gpus = [ "intel" ];
  # PCI addresses for NVIDIA PRIME; only machines with NVIDIA next to
  # another GPU need them.
  gpuBusIds = { };
  # The disk fresh-install.sh installs on (modules/system/disko.nix). It
  # sets this to the disk picked during the install.
  disk = "/dev/disk/by-id/example-laptop-intel";

  # --- Memory ---
  # Little RAM, 4 GiB or so: variables.nix has what that changes.
  lowMemory = true;

  # --- SSH host key ---
  # The machine's SSH host key (/etc/ssh/ssh_host_ed25519_key.pub), for
  # the machines that log in to it to check it by (system/ssh.nix).
  # fresh-install.sh sets it on a machine that runs an SSH server (one
  # with sshAuthorizedKeys in its user.json). null: not pinned.
  sshHostKey = null;

  # --- Keyboard ---
  # TTY keymap (`localectl list-keymaps`): plain virtual consoles, and the
  # LUKS passphrase prompt (system/base.nix).
  consoleKeyMap = "br-abnt2";
  # Hyprland's XKB layout, variant and model.
  keyboardLayout = "br";
  keyboardVariant = "";
  keyboardModel = "abnt2";

  # --- Monitors ---
  # Laid out automatically; list them here to pin a mode, position or
  # scale, as in
  #   { output = "DP-1"; mode = "2560x1440@144"; position = "0x0"; scale = 1; }
  monitors = [ { output = "eDP-1"; mode = "preferred"; position = "0x0"; scale = 1; } ];

  # --- Modules ---
  # Files in modules/ this machine leaves out. fresh-install.sh's module
  # picker writes this; docs/modules.md says what each one is.
  disabledModules = [
    "system/secrets.nix"                # secrets encrypted for an age key of your own (docs/secrets.md)
    "system/backup.nix"                 # nightly backups to a Proton Drive account
    "network/protonvpn.nix"             # needs a ProtonVPN account, kept in those secrets
    "network/tailscale.nix"             # needs a Tailscale network to join
    "network/tor.nix"                   # a Tor daemon, for one launcher
    "apps/amazfit.nix"                  # for an Amazfit watch
    "desktop/macropad.nix"              # for one model of macro pad
    "desktop/soundpad.nix"              # a soundboard and its daemon
    "gaming/heroic.nix"                 # the Epic, GOG and Amazon libraries
    "gaming/minecraft.nix"
    "gaming/roblox.nix"
    "gaming/crossmacro.nix"             # macros
    "gaming/input-remapper.nix"         # remaps the keys of keypads and mice
    "gaming/openrazer.nix"              # Razer devices' lighting
    "gaming/trainers.nix"               # game trainers
    "gaming/vr.nix"                     # ALVR needs a GPU that can render VR
    "gaming/vrchat-avatars.nix"         # Unity Hub, Blender, ALCOM
    "gaming/niflheim.nix"
    "virtualisation/windows-vm.nix"     # a Windows VM that starts at boot
    "virtualisation/audio-routing.nix"  # that VM's virtual mic
    "virtualisation/waydroid.nix"       # Android apps: wants 8 GiB of RAM or more
  ];
}
