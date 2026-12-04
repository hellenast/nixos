{ ... }:

# Finding out early that the disk is going bad, instead of when a file
# won't open: a monthly check of everything stored on it, and a watch on
# what the drive reports about itself. Both only report (and repair what
# btrfs can); neither touches the layout, which is system/disko.nix.
{
  # --- btrfs scrub ---
  # btrfs keeps a checksum of every block. A scrub reads the whole volume
  # and compares, which is the only way to notice a block that went bad
  # without anything reading it. Metadata is stored twice on a single disk,
  # so a bad copy is repaired from the good one; a damaged file is named in
  # the log (`journalctl -u 'btrfs-scrub@*'`, `sudo btrfs scrub status /`)
  # and comes back from the backup (system/backup.nix).
  #
  # Every subvolume (root, home, nix, log, ...) is the same volume, so "/"
  # covers all of them. It runs at idle I/O priority, and a month the
  # machine was off for is caught up at the next boot.
  services.btrfs.autoScrub = {
    enable = true;
    interval = "monthly";
    fileSystems = [ "/" ];
  };

  # --- SMART ---
  # Drives count their own errors, worn-out spare blocks and temperature.
  # smartd reads that every half hour and says so when a value turns bad
  # or a self-check fails: a desktop notification (through
  # systembus-notify, as earlyoom's do in system/memory.nix), a line on
  # every open terminal, and `journalctl -u smartd`. A warning here usually
  # comes weeks before the drive fails, which is the time to check the
  # backup and order a new one. It finds the drives by itself.
  services.smartd = {
    enable = true;
    notifications.systembus-notify.enable = true;
  };
}
