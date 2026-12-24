#!/usr/bin/env bash
# Checks that the live stick (installer/live.nix) holds everything an
# install needs, so that it works with no network: for each machine in
# hosts/, a machine nobody has seen (another name, user, keyboard, disk
# and hardware scan), in a config repo of its own, as fresh-install.sh
# starts one: the template, with the OS as its input through the lock the
# installer writes. And for that machine the two things an install builds:
# its core system and the script that partitions its disk.
# tests/offline-install.py then follows both down to what the ISO holds.
#
# What it catches: a package the install would have to download because
# the ISO only held what the OS's own machines use (the partitioning
# script wanted ZFS's tools, which a live session without ZFS didn't
# have), or a build tool missing for one of the small derivations that
# differ from machine to machine.
#
# It builds what the ISO holds (not the ISO itself), so it takes as long
# as that does the first time: .github/workflows/release-iso.yml runs it
# before publishing. Here:
#
#   bash tests/offline-install.sh
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
nix=(nix --extra-experimental-features "nix-command flakes")

# The OS as git has it, uncommitted changes included: what the ISO is
# built from. And the made-up machines' config repo, next to it.
mkdir "$work/repo" "$work/strangers"
git -C "$repo" ls-files -z | tar -C "$repo" --null -T - -cf - | tar -C "$work/repo" -xf -
cp -r "$work/repo/templates/config/." "$work/strangers/"
mkdir "$work/strangers/hosts"
"${nix[@]}" eval --raw "path:$work/repo#lib.configLock" >"$work/strangers/flake.lock"

strangers=()
for host in "$repo"/hosts/*/; do
    host=$(basename "$host")
    [[ -f $repo/hosts/$host/variables.nix && -f $repo/hosts/$host/hardware-configuration.nix ]] || continue
    stranger=stranger-$host
    mkdir "$work/strangers/hosts/$stranger"
    # What an install changes: the disk and the keyboard here, who it's
    # for in user.json, and the hardware scan.
    sed -E -e 's|^( *disk = ).*|\1"/dev/disk/by-id/virtio-SOMEONE-ELSES";|' \
        -e 's|^( *consoleKeyMap = ).*|\1"de";|' -e 's|^( *keyboardLayout = ).*|\1"de";|' \
        -e 's|^( *keyboardVariant = ).*|\1"nodeadkeys";|' -e 's|^( *keyboardModel = ).*|\1"pc105";|' \
        "$repo/hosts/$host/variables.nix" >"$work/strangers/hosts/$stranger/variables.nix"
    cat >"$work/strangers/hosts/$stranger/user.json" <<'JSON'
{ "username": "someone", "userDescription": "Someone Else", "timeZone": "Europe/Lisbon", "defaultLocale": "pt_PT.UTF-8" }
JSON
    cat >"$work/strangers/hosts/$stranger/hardware-configuration.nix" <<'NIX'
{ lib, modulesPath, ... }:
{
  imports = [ (modulesPath + "/profiles/qemu-guest.nix") ];
  boot.initrd.availableKernelModules = [ "ata_piix" "virtio_pci" "xhci_pci" "usbhid" "usb_storage" "sd_mod" "virtio_blk" "sdhci_pci" ];
  boot.kernelModules = [ "kvm-amd" ];
  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
}
NIX
    strangers+=("$stranger")
done
((${#strangers[@]})) || { echo "!! No machine in hosts/ to start from." >&2; exit 1; }

echo "==> Building what the live ISO holds"
# shellcheck disable=SC2016 # Nix's ${...}, not the shell's
held=$("${nix[@]}" build --impure --no-link --print-out-paths --expr '
  let
    live = (builtins.getFlake "path:'"$work/repo"'").legacyPackages.x86_64-linux.installerSystems.live;
  in live.pkgs.closureInfo {
    rootPaths = live.config.isoImage.storeContents ++ [ live.config.system.build.toplevel ];
  }')
echo "    $(wc -l <"$held/store-paths") store paths."

# The OS itself is the config's one input: an install evaluates from the
# copy on the stick, which has to be there.
os=$(sed -n 's|.*"path": *"\(/nix/store/[^"]*\)".*|\1|p' "$work/strangers/flake.lock" | head -n 1)
if [[ -z $os ]] || ! grep -qxF "$os" "$held/store-paths"; then
    echo "!! The live ISO doesn't hold the OS's own source (${os:-no path in the lock}): no config could be evaluated offline." >&2
    exit 1
fi

failed=0
for stranger in "${strangers[@]}"; do
    echo "==> ${stranger#stranger-}, as someone else's machine"
    core=$("${nix[@]}" eval --raw "path:$work/strangers#coreSystems.\"$stranger\".drvPath")
    disk=$("${nix[@]}" eval --raw "path:$work/strangers#nixosConfigurations.\"$stranger\".config.system.build.destroyFormatMount.drvPath")
    python3 "$repo/tests/offline-install.py" "$held/store-paths" "$core" "$disk" | sed 's/^/    /' || failed=1
done
if ((failed)); then
    echo "!! An install from the live stick would need the network for the above (installer/default.nix decides what the stick holds)." >&2
    exit 1
fi
echo "Every one of them installs from the stick alone."
