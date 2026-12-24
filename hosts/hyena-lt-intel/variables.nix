# hyena-lt-intel: the home laptop. Intel CPU and its integrated graphics,
# ABNT2 keyboard.
#
# Every machine in hosts/ sets all of these; docs/machines.md explains each
# one. The hostname is this folder's name.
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
  disk = "/dev/disk/by-id/nvme-SWG256G-112HI_34DE071B04C900005168";
  # 3.5 GiB of RAM: a bigger zram, earlyoom stepping in sooner, and
  # Hyprland in the shell's game mode all the time (the default, off, is
  # in the shared variables.nix).
  lowMemory = true;

  # --- SSH host key ---
  # This machine's SSH host key (/etc/ssh/ssh_host_ed25519_key.pub), which
  # the desktop's deploy-laptops checks it by (system/ssh.nix): a machine
  # answering with any other key is refused. fresh-install.sh sets it to the
  # key it makes during the install. null: not pinned, and deploy-laptops
  # skips the machine.
  sshHostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAJnhK6pTL42vrfLhBuqpO+qI33DA6Ntc13J3SiuT7Kb";

  # --- Keyboard ---
  # TTY keymap (`localectl list-keymaps`): plain virtual consoles, and the
  # LUKS passphrase prompt (system/base.nix).
  consoleKeyMap = "br-abnt2";
  # Hyprland's XKB layout, variant and model. "br" is ABNT2 by default,
  # dead keys included; the abnt2 model gets the keypad's comma right.
  keyboardLayout = "br";
  keyboardVariant = "";
  keyboardModel = "abnt2";

  # --- Monitors ---
  # The built-in screen, at its native mode and unscaled, like the other
  # laptop's: left to Hyprland ("auto"), everything came out too big.
  # External monitors are laid out automatically; list them here (like
  # hosts/hyena does) to pin their mode and position.
  monitors = [
    { output = "eDP-1"; mode = "preferred"; position = "0x0"; scale = 1; }
  ];

  # --- Modules ---
  # Files in modules/ this machine leaves out. fresh-install.sh's module
  # picker writes this.
  disabledModules = [
    "virtualisation/windows-vm.nix"     # built around the desktop's USB mic, and starts at boot
    "virtualisation/audio-routing.nix"  # the Windows VM's virtual mic
    "apps/beeper-bridges.nix"           # runs on one machine only: the desktop, then the cloud server
    "network/tailscale.nix"             # the Ragnarok test server's network: the desktop only
    "gaming/heroic.nix"                 # the Epic, GOG and Amazon libraries: not on this laptop (ProtonPlus stays, for Steam)
    "gaming/vrchat-avatars.nix"         # Unity Hub, Blender, ALCOM: avatars are made on the desktop
    "gaming/vr.nix"                     # ALVR needs a GPU that can render VR
    "gaming/crossmacro.nix"             # macros and the Roblox anti-AFK toggle: the desktop only
    "gaming/input-remapper.nix"         # the Razer keypad's keys: the keypad stays with the desktop
    "gaming/openrazer.nix"              # the Razer keypad's lighting
    "network/tor.nix"                   # its daemon holds 88 MiB all the time, for one launcher
    "virtualisation/waydroid.nix"       # Android doesn't fit in 3.5 GiB of RAM
    "desktop/soundpad.nix"              # the soundboard and its daemon: not on this laptop
    "desktop/flatpak-store.nix"         # Bazaar, the Flathub store: for other people's machines
  ];
}
