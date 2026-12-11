# hyena-lt-ryzen-nvidia: the work laptop, an ASUS TUF Gaming A15. AMD Ryzen
# CPU without integrated graphics, so its NVIDIA GPU (an RTX 2050) runs
# everything, the built-in screen included: no PRIME. ABNT2 keyboard.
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
  cpu = "amd";
  # Every GPU vendor in the machine: "amd", "intel" and/or "nvidia". Only
  # NVIDIA: the Ryzen 7 7435HS has no integrated graphics.
  gpus = [ "nvidia" ];
  # PCI addresses for NVIDIA PRIME; not needed with a single GPU.
  gpuBusIds = { };
  # The disk fresh-install.sh installs on (modules/system/disko.nix): the
  # Samsung NVMe.
  disk = "/dev/disk/by-id/nvme-SAMSUNG_MZVL8512HELU-00BTW_S7J1NX4X668372";

  # --- SSH host key ---
  # This machine's SSH host key (/etc/ssh/ssh_host_ed25519_key.pub), which
  # the desktop's deploy-laptops checks it by (system/ssh.nix): a machine
  # answering with any other key is refused. fresh-install.sh sets it to the
  # key it makes during the install. null: not pinned, and deploy-laptops
  # skips the machine.
  sshHostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBEbB0HGdMv1ODdTSrSqNm/TcjF0y7AUz/rwUfrQoyfz";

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
  # The built-in screen, at its native mode and unscaled: it is a 15.6"
  # 1920x1080 panel, and Hyprland's "auto" picks 1.5 for it, which leaves
  # a 1280x720 desktop with everything too big. External monitors are laid
  # out automatically; list them here (like hosts/hyena does) to pin their
  # mode and position.
  monitors = [
    { output = "eDP-1"; mode = "preferred"; position = "0x0"; scale = 1; }
  ];

  # --- Environments ---
  # What belongs to the job stays in its folder: its tokens, npm
  # registries, Claude account, Azure sign-in and clusters are in use
  # inside ~/projects/company-a and nowhere else (docs/environments.md).
  # Its repositories are cloned into that folder.
  environments = {
    company-a.folders = [ "projects/company-a" ];
  };

  # --- Modules ---
  # Files in modules/ this machine leaves out. fresh-install.sh's module
  # picker writes this.
  disabledModules = [
    "desktop/macropad.nix"              # the macro pad stays with the desktop
    "gaming/vr.nix"                     # an RTX 2050 is below what ALVR/SteamVR need
    "virtualisation/windows-vm.nix"     # built around the desktop's USB mic, and starts at boot
    "virtualisation/audio-routing.nix"  # the Windows VM's virtual mic
    "virtualisation/waydroid.nix"
    "apps/beeper-bridges.nix"           # runs on one machine only: the desktop, then the cloud server
    "network/tailscale.nix"             # the Ragnarok test server's network: the desktop only
    "gaming/vrchat-avatars.nix"         # Unity Hub, Blender, ALCOM: avatars are made on the desktop
    "gaming/crossmacro.nix"             # macros and the Roblox anti-AFK toggle: the desktop only
    "gaming/input-remapper.nix"         # the Razer keypad's keys: the keypad stays with the desktop
    "gaming/openrazer.nix"              # the Razer keypad's lighting
  ];
}
