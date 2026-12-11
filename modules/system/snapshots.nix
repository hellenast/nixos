{ username, ... }:

# Hourly snapshots of /home on the disk itself (snapper), for getting back a
# file deleted or overwritten a few hours ago without going to the nightly
# backup (system/backup.nix). See docs/backups.md, "The last few days".
#
# btrfs snapshots share every block with the live files, so one costs only
# what changed since: a snapshot is free until files change, and a deleted
# file keeps its space until the last snapshot holding it is gone. They
# live on the same disk, so they're no backup: the disk going takes them
# along.
{
  services.snapper.configs.home = {
    SUBVOLUME = "/home";

    # The user can list snapshots, compare them and undo changes
    # (`snapper -c home ...`) without sudo, and browse
    # /home/.snapshots/<n>/snapshot/ directly: SYNC_ACL gives the allowed
    # users read access to the root-owned .snapshots folder.
    ALLOW_USERS = [ username ];
    SYNC_ACL = true;

    # One an hour, kept for a day, plus one a day kept for a week. Kept
    # short on purpose: something big deleted from /home (a game, a VM
    # disk) only frees its space once the week is over, unless its
    # snapshots are deleted by hand (docs/backups.md says how). Older
    # history is the nightly backup's job.
    TIMELINE_CREATE = true;
    TIMELINE_CLEANUP = true;
    TIMELINE_LIMIT_HOURLY = 24;
    TIMELINE_LIMIT_DAILY = 7;
    TIMELINE_LIMIT_WEEKLY = 0;
    TIMELINE_LIMIT_MONTHLY = 0;
    TIMELINE_LIMIT_QUARTERLY = 0;
    TIMELINE_LIMIT_YEARLY = 0;
  };

  # snapper keeps its snapshots in a .snapshots subvolume inside the one it
  # snapshots, and doesn't make it itself. "v" makes it a subvolume (not a
  # plain folder) on btrfs; on an installed machine it appears at the next
  # deploy. Being a subvolume of its own, it isn't inside the snapshots of
  # /home either. The nightly backup reads /home/<user>, so it never sees
  # it.
  systemd.tmpfiles.rules = [ "v /home/.snapshots 0750 root root -" ];
}
