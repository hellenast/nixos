# Every NixOS module, grouped by area — see docs/modules.md for what each
# one does. Every machine gets all of them, except the ones its
# hosts/<name>/variables.nix lists in disabledModules (docs/machines.md).
# Where a module depends on another one, it says so next to its line;
# fresh-install.sh's module picker follows the same dependencies
# (MODULE_NEEDS there), so a new one goes in both places.
#
# The user's own desktop/apps/dotfiles (home-manager) live in ./home and are
# wired up in flake.nix, not here, as is each machine's
# hosts/<name>/hardware-configuration.nix.
{
  imports = [
    # --- System: disk, boot, hardware, core services ---
    ./system/disko.nix
    ./system/boot.nix
    ./system/branding.nix
    ./system/gpu.nix
    ./system/hardware.nix
    ./system/base.nix
    ./system/nix.nix
    # Needs system/nix.nix: its menu's Deploy runs `deploy`.
    ./system/settings.nix
    ./system/memory.nix
    ./system/scheduler.nix
    ./system/power.nix
    ./system/disk-health.nix
    # Hourly snapshots of /home on the disk (docs/backups.md).
    ./system/snapshots.nix
    # The desktop's SSH access to the other machines.
    ./system/ssh.nix
    # Needed by network/protonvpn.nix. fresh-install.sh leaves both out if
    # it can't find the age key (docs/installing.md).
    ./system/secrets.nix
    # Nightly backups to Proton Drive (docs/backups.md). Does nothing on a
    # machine until `proton-drive auth login` has been run on it once.
    ./system/backup.nix

    # --- Desktop session ---
    ./desktop/session.nix
    ./desktop/audio.nix
    ./desktop/caelestia.nix
    ./desktop/thunar.nix
    # AppImages open with a double click.
    ./desktop/appimage.nix
    ./desktop/disks.nix
    ./desktop/system-monitor.nix
    # Needed by apps/amazfit.nix and gaming/roblox.nix (Flatpak installs).
    ./desktop/flatpak.nix
    # Bazaar, a store for Flathub. Needs desktop/flatpak.nix.
    ./desktop/flatpak-store.nix
    # Its binds go into home/hyprland.nix's Hyprland config. The soundboard
    # profile plays through virtualisation/windows-vm.nix's VM, but the rest
    # works without it.
    ./desktop/macropad.nix
    # A soundboard of its own, apart from the VM's: sound files into a
    # virtual microphone. Needs desktop/audio.nix's PipeWire.
    ./desktop/soundpad.nix

    # --- Apps ---
    ./apps/dev.nix
    ./apps/ai.nix
    # Claude Code's memory, shared by every machine (docs/ai-memory.md).
    # Needs system/secrets.nix: its token is a sops secret.
    ./apps/ai-memory.nix
    ./apps/amazfit.nix
    # Only one machine may run it at a time (docs/beeper-bridges.md): the laptops
    # leave it out, and the desktop will once the cloud server takes over.
    ./apps/beeper-bridges.nix

    # --- Gaming ---
    ./gaming/steam.nix
    # The Epic, GOG and Amazon libraries. Its GameMode and MangoHud
    # switches use what gaming/steam.nix sets up, but Heroic itself works
    # without it.
    ./gaming/heroic.nix
    # Proton and Wine builds for those two: only useful with
    # gaming/steam.nix or gaming/heroic.nix.
    ./gaming/protonplus.nix
    ./gaming/minecraft.nix
    ./gaming/roblox.nix
    # Its anti-AFK toggle is for Roblox (gaming/roblox.nix), but CrossMacro
    # itself works without it.
    ./gaming/crossmacro.nix
    ./gaming/input-remapper.nix
    ./gaming/openrazer.nix
    # Needs gaming/steam.nix: trainers run inside Steam's Proton games.
    ./gaming/trainers.nix
    # ALVR streams SteamVR, so this is only useful with gaming/steam.nix.
    ./gaming/vr.nix
    # Unity Hub, ALCOM and Blender, for making VRChat avatars.
    ./gaming/vrchat-avatars.nix
    ./gaming/niflheim.nix

    # --- VMs and containers ---
    ./virtualisation/windows-vm.nix
    # The virtual mic the Windows VM's voice changer feeds into. Goes
    # together with windows-vm.nix, and needs desktop/audio.nix's PipeWire.
    ./virtualisation/audio-routing.nix
    ./virtualisation/waydroid.nix

    # --- Network ---
    ./network/protonvpn.nix
    # Its launcher runs Vesktop, from home/apps/vesktop.nix.
    ./network/tor.nix
    ./network/tailscale.nix
    # Laptops: SSH, mDNS and Steam discovery open on the home Wi-Fi only.
    # Needs system/secrets.nix: the home Wi-Fi names are a sops secret.
    ./network/home-network.nix
  ];
}
