{ lowMemory, ... }:

# Memory pressure handling: compressed swap in RAM ahead of the disk, and
# staying responsive if something eats all the RAM anyway. Tuned on the
# desktop's 60GB, but nothing here depends on that much.
{
  # zram: compressed swap in RAM. The kernel prefers the swap device with
  # the higher priority, and zram's default (5) beats the disk swapfile's
  # (-2, from disko.nix), so zram is used first and the disk swapfile only
  # once zram is full — at the default 50% of RAM, that's a lot of headroom.
  #
  # With little RAM (lowMemory), half of it fills up fast: on 3.5 GiB, zram
  # was full and gigabytes had gone on to the disk swapfile, which is where
  # the stalls come from. zstd packs this kind of memory about 2:1 (1.5 GiB
  # into 767 MiB there), so zram as large as RAM itself takes about half of
  # it when full, and keeps twice as much off the disk as the default.
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = if lowMemory then 100 else 50;
  };

  # When memory gets tight the kernel frees some in one of two ways: it
  # drops cached files, which have to be read from the disk again when
  # they're next needed, or it swaps out memory programs aren't using.
  # swappiness (0-200) says which it prefers; 100 means both cost the same.
  #
  # With swap on a disk, low is right, and this used to be 10. But swap is
  # zram here: a swapped page stays in RAM, compressed, and comes back in
  # microseconds, far faster than a file comes back from even an NVMe. So
  # swapping is the cheap choice and the file cache the one worth keeping:
  # 180, the usual value for zram. It doesn't make the machine swap sooner,
  # only pick differently once it has to free something. Hibernation is
  # disabled (power.nix), so swap doesn't need to be kept free for it.
  boot.kernel.sysctl."vm.swappiness" = 180;

  # When a swapped page is needed, the kernel also reads the pages stored
  # next to it (8 at a time by default, 2^3), which saves seeks on a
  # spinning disk. In zram there's nothing to seek and every extra page is
  # decompressed for nothing: 0 reads just the one asked for.
  boot.kernel.sysctl."vm.page-cluster" = 0;

  # earlyoom kills the worst offender before the kernel's own OOM killer
  # would. The kernel only acts once memory is completely exhausted, by
  # which point the desktop has usually been frozen for a while.
  #
  # Both thresholds must be crossed (less than 5% free RAM and less than 10%
  # free swap): with zram, low swap on its own is normal. Notifications go
  # through systembus-notify, which enableNotifications turns on. Upstream
  # warns this lets any local user spam the session with notifications —
  # fine on a single-user desktop.
  services.earlyoom = {
    enable = true;
    freeMemThreshold = 5;
    freeSwapThreshold = 10;
    enableNotifications = true;
  };
}
