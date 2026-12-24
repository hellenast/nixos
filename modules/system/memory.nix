{ config, lib, lowMemory, ... }:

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

  # The kernel frees memory in the background (kswapd) once free RAM drops
  # below a mark, and stops at a second, higher one. A program asking for
  # more than what's free at that moment has to free it itself, and waits
  # meanwhile: that wait is the stutter. The marks are 0.1% of RAM apart
  # by default (10, in ten-thousandths), 3.5 MiB of a laptop's 3.5 GiB, which
  # one browser tab uses up before kswapd has done anything. 125 puts them
  # 1.25% apart, so the background work starts earlier and stays ahead:
  # the usual value with zram, where freeing is compressing and cheap.
  boot.kernel.sysctl."vm.watermark_scale_factor" = 125;

  # When memory gets fragmented the kernel raises those marks for a while
  # and frees far more than was asked for, to put larger blocks back
  # together. With zram that means compressing a burst of pages nobody
  # needed gone. 0 turns the raise off (the default is 15000, 150%).
  boot.kernel.sysctl."vm.watermark_boost_factor" = 0;

  # What was used during the last second is never freed. Without this,
  # when everything in RAM is in use at once, the kernel keeps evicting
  # pages that are needed again right away, and the machine spends its
  # time on that instead of on the programs: frozen, but never quite out
  # of memory, so nothing gets killed. With it, the kernel's OOM killer
  # ends the largest program at that point instead. (An option of the
  # multi-generational LRU, which this kernel uses; 0, off, by default.)
  boot.kernel.sysfs.kernel.mm.lru_gen.min_ttl_ms = 1000;

  # earlyoom kills the worst offender before the kernel's own OOM killer
  # would. The kernel only acts once memory is completely exhausted, by
  # which point the desktop has usually been frozen for a while.
  #
  # Both thresholds must be crossed (less than 5% free RAM and less than 10%
  # free swap): with zram, low swap on its own is normal. Notifications go
  # through systembus-notify, which enableNotifications turns on. Upstream
  # warns this lets any local user spam the session with notifications —
  # fine on a single-user desktop.
  #
  # With little RAM (lowMemory), 10% of the swap left is far too late. The
  # swap is zram plus the 8 GiB swapfile (disko.nix): 11.5 GiB on 3.5 GiB
  # of RAM, so 10% left means over 10 GiB swapped out, nearly 7 of them on
  # the disk, and the machine was already stalling with 2.4 there. At 60%
  # left, zram is full and about 1 GiB has gone on to the disk.
  services.earlyoom = {
    enable = true;
    freeMemThreshold = 5;
    freeSwapThreshold = if lowMemory then 60 else 10;
    enableNotifications = true;
  };

  # systemd-oomd, which NixOS turns on by default, is a second killer of
  # the same kind, but it acts only on the cgroups it's told to watch, and
  # nothing here tells it to (`oomctl` lists none): it runs and does
  # nothing. earlyoom does that job, so with little RAM (lowMemory) oomd
  # isn't started, which also saves the few MiB it holds.
  systemd.oomd.enable = !lowMemory;

  # speech-dispatcher (text to speech, for screen readers and browsers'
  # speech API) is started through its socket the first time anything
  # connects; Chromium-based apps such as VSCodium probe it when they
  # start, without speaking. Upstream's unit then keeps it, and the voice
  # modules it starts, for good (`-t 0`): about 14 MiB plus 20 MiB in swap
  # on a low-memory laptop, with nothing connected. With a timeout it exits a
  # minute after its last client leaves, and the socket starts it again
  # when one comes back.
  systemd.user.services.speech-dispatcher.serviceConfig.ExecStart = lib.mkIf config.services.speechd.enable [
    ""
    "${config.services.speechd.package}/bin/speech-dispatcher -s -t 60"
  ];
}
