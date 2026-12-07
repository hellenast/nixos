# Declarative disk layout, applied once with disko from the NixOS live ISO
# during a from-scratch install (docs/installing.md) instead of
# partitioning/formatting by hand. On every normal rebuild, this module also
# supplies `fileSystems`, `swapDevices` and `boot.initrd.luks.devices` —
# which is why hardware-configuration.nix doesn't.
#
# Layout: a plaintext 512M EFI System Partition (systemd-boot has to read it
# before anything is decrypted; it only holds the kernel/initrd), then one
# LUKS2 partition filling the rest of the disk. Inside it is a btrfs volume
# with root/home/nix/log subvolumes and a swapfile subvolume, so everything
# except /boot sits behind one passphrase at boot.
#
# The disk is the machine's `disk` (hosts/<name>/variables.nix): a stable
# /dev/disk/by-id path, not /dev/nvme0n1, so a change in device enumeration
# can't point this at the wrong drive. fresh-install.sh sets it to the disk
# picked during the install. Only formatting uses it: the filesystems are
# found by partition label afterwards, so it can't break a running system.
{ inputs, disk, ... }:

let
  # How every subvolume is mounted. These are read at mount time, so on an
  # installed machine a change here needs no reformatting: it applies from
  # the next boot at the latest.
  mountOptions = [
    # Files are compressed as they're written, and btrfs skips the ones
    # that don't shrink (videos, archives, most game data). The Nix store
    # and logs come out at about half their size. zstd at its default
    # level costs less CPU than the disk writes it saves. Only what's
    # written from then on: files already there stay as they are until
    # they're rewritten, which `sudo btrfs filesystem defragment -r -czstd
    # /home` does for one subvolume (the same for /). The Nix store is
    # mounted read-only, which that command refuses: mount the subvolume a
    # second time first, on an empty folder (`sudo mount -o subvol=/nix
    # /dev/mapper/crypted <folder>`), and run it on <folder>/store.
    "compress=zstd"
    # Don't record when each file was last read. The default (relatime)
    # still turns many reads into a write, for a date nothing here uses.
    "noatime"
  ];
in
{
  imports = [ inputs.disko.nixosModules.disko ];

  disko.devices = {
    disk = {
      main = {
        type = "disk";
        device = disk;
        content = {
          type = "gpt";
          partitions = {
            ESP = {
              size = "512M";
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot";
                # FAT has no per-file permissions: these masks set them for
                # the whole partition. Root-only, because systemd-boot keeps
                # its random seed here (/boot/loader/random-seed) and
                # complains on every boot when other users can read it.
                mountOptions = [ "fmask=0077" "dmask=0077" ];
              };
            };
            luks = {
              size = "100%";
              content = {
                type = "luks";
                name = "crypted";
                # No passwordFile/keyFile on purpose: disko asks for the
                # passphrase while partitioning, and with no key file in the
                # config, the initrd asks for it on every boot too.
                settings = {
                  allowDiscards = true; # SSD: let TRIM reach the underlying device
                };
                content = {
                  type = "btrfs";
                  extraArgs = [ "-f" ];
                  subvolumes = {
                    "/root" = {
                      mountpoint = "/";
                      inherit mountOptions;
                    };
                    "/home" = {
                      mountpoint = "/home";
                      inherit mountOptions;
                    };
                    "/nix" = {
                      mountpoint = "/nix";
                      inherit mountOptions;
                    };
                    "/log" = {
                      mountpoint = "/var/log";
                      inherit mountOptions;
                    };
                    # Not compressed: the swapfile is made without
                    # copy-on-write, and btrfs never compresses such files,
                    # whatever the volume's options say.
                    "/swap" = {
                      mountpoint = "/.swapvol";
                      swap.swapfile.size = "8G"; # matches the old dedicated swap partition
                    };
                  };
                };
              };
            };
          };
        };
      };
    };
  };
}
