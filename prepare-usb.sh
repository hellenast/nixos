#!/usr/bin/env bash
# Makes a USB stick for installing any machine in hosts/ from scratch
# (docs/installing.md). Any stick with room for the ISO and a bit more:
#   partitions 1-2  the installer ISO (boots in UEFI and BIOS mode). With
#                   Nix around (NixOS or not), the one this repo builds
#                   (installer/iso.nix), which has a `fresh-install`
#                   command; without it, or with --download, NixOS's own
#                   minimal ISO, downloaded; --iso writes another one.
#   partition 3     FAT32 "NIXCFG", the rest of the stick: this repo (working
#                   tree and .git) with the age key next to flake.nix, which
#                   fresh-install.sh finds and installs. And an empty
#                   personal-secrets/ folder, for collecting someone's own
#                   tokens before their old system is erased (its README).
#
# For a virtual machine, --vm DIR writes no stick: it puts the installer ISO
# and nixcfg.iso, a disc with what NIXCFG would hold, in DIR, to attach to
# the VM as two CD/DVD drives. And --folder DIR writes no stick either: it
# puts the installer ISO, and NIXCFG's succubi-os/ and personal-secrets/ as
# plain folders, in DIR, to put on sticks by other means (any tool that
# writes an ISO, and a stick labelled NIXCFG for the folders). For both, root
# is only needed to read the age key.
#
# Usage: sudo bash prepare-usb.sh [OPTIONS] [DEVICE]
#        sudo bash prepare-usb.sh --vm DIR [OPTIONS]
#        sudo bash prepare-usb.sh --folder DIR [OPTIONS]
#   DEVICE         the stick, e.g. /dev/sdb (default: asks among USB drives)
#   --vm DIR       the two ISOs for a virtual machine, in DIR, instead
#   --folder DIR   the ISO and NIXCFG's files, in DIR, instead
#   --iso FILE     write this ISO instead of building or downloading one
#   --download     download NixOS's minimal ISO even with Nix around
#   --key FILE     the age key to put on it (default: /var/lib/sops-nix/key.txt)
#   --no-key       leave the age key off
#   --config-only  only refresh NIXCFG (repo and key) on a stick made before,
#                  with --vm, only nixcfg.iso, and with --folder, only
#                  succubi-os/
#
# prepare-usb.ps1 does the same from Windows.
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
KEY=/var/lib/sops-nix/key.txt
MIN_CONFIG_MIB=256 # the repo takes a few MiB; FAT32 wants some room anyway

ISO='' DOWNLOAD=0 WITH_KEY=1 CONFIG_ONLY=0 DEV='' VM_DIR='' FOLDER=''

die() {
    echo "!! $*" >&2
    exit 1
}
warn() { echo "!! $*" >&2; }

while (($#)); do
    case $1 in
        --iso)
            ISO=${2-}
            [[ -f $ISO ]] || die "--iso needs an ISO file."
            ISO=$(realpath "$ISO")
            shift
            ;;
        --download) DOWNLOAD=1 ;;
        --key)
            KEY=${2-}
            [[ -f $KEY ]] || die "--key needs the age key's file."
            KEY=$(realpath "$KEY")
            shift
            ;;
        --no-key) WITH_KEY=0 ;;
        --config-only) CONFIG_ONLY=1 ;;
        --vm)
            VM_DIR=${2-}
            [[ -n $VM_DIR ]] || die "--vm needs a folder for the ISOs."
            shift
            ;;
        --folder)
            FOLDER=${2-}
            [[ -n $FOLDER ]] || die "--folder needs a folder to write to."
            shift
            ;;
        -h | --help)
            sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'
            exit 0
            ;;
        -*) die "Unknown option $1 (see --help)." ;;
        *) DEV=$1 ;;
    esac
    shift
done
[[ -f $REPO/flake.nix ]] || die "$REPO doesn't look like the repo."
[[ -z $VM_DIR || -z $FOLDER ]] || die "--vm and --folder are two different things: pick one."
[[ -z $VM_DIR$FOLDER || -z $DEV ]] || die "--vm and --folder write no stick: leave out $DEV."
if [[ -z $VM_DIR$FOLDER ]] && ((EUID != 0)); then die "Run it as root: sudo bash prepare-usb.sh"; fi
if ((WITH_KEY)) && [[ -e $KEY && ! -r $KEY ]]; then
    die "Can't read the age key ($KEY) without root: sudo bash prepare-usb.sh ..., or --no-key to go without it."
fi

# Nix, when it's there: NixOS has it, and so does any Linux it was
# installed on (in /nix/var/nix/profiles/default, which sudo's PATH skips).
NIX=''
for candidate in "$(command -v nix || true)" /nix/var/nix/profiles/default/bin/nix /run/current-system/sw/bin/nix; do
    if [[ -n $candidate && -x $candidate ]]; then
        NIX=$candidate
        break
    fi
done

# As the user who ran sudo, for what doesn't need root (builds, downloads).
as_user() {
    if ((EUID == 0)) && [[ -n ${SUDO_USER-} && $SUDO_USER != root ]]; then
        sudo -H -u "$SUDO_USER" "$@"
    else
        "$@"
    fi
}
nix_cmd() { as_user "$NIX" --extra-experimental-features "nix-command flakes" "$@"; }

# Every command that's needed, or what to install for the missing ones.
# Package names differ a bit between distributions; these are the usual.
need() {
    local cmd missing=()
    declare -A package=([sfdisk]="fdisk or util-linux" [partx]=util-linux [lsblk]=util-linux
        [blockdev]=util-linux [mkfs.vfat]=dosfstools [udevadm]=systemd [cmp]=diffutils
        [sha256sum]=coreutils [curl]=curl)
    for cmd in "$@"; do
        command -v "$cmd" >/dev/null || missing+=("$cmd (${package[$cmd]:-$cmd})")
    done
    ((${#missing[@]} == 0)) || die "Missing commands; install them with the package manager: ${missing[*]}"
}

# --- The ISO ---

# What the stick boots: a given ISO, the repo's own build, or NixOS's.
# Sets ISO.
get_iso() {
    if [[ -n $ISO ]]; then return 0; fi
    if [[ -n $NIX ]] && ((!DOWNLOAD)); then
        echo "==> Building the installer ISO from $REPO (the first time: ~75 MiB of downloads, a few minutes)"
        local out isos
        out=$(nix_cmd build --no-link --print-out-paths "path:$REPO#installer-iso")
        isos=("${out%%$'\n'*}"/iso/*.iso)
        ISO=${isos[0]}
        [[ -f $ISO ]] || die "The build produced no ISO."
    else
        if [[ -z $NIX ]]; then echo "==> No Nix here, so NixOS's own installer ISO it is (without the fresh-install command)"; fi
        download_iso "$1"
    fi
}

# download_iso DIR — the latest minimal ISO of the NixOS release the flake
# follows, into DIR, checked against its published SHA-256. One already
# there with the right checksum is reused; older ones are removed.
download_iso() {
    local dir=$1 channel arch base sums sha name old
    need curl sha256sum
    channel=$(sed -n 's|.*nixpkgs\.url *= *"github:nixos/nixpkgs/\(nixos-[0-9a-z.]*\)".*|\1|ip' "$REPO/flake.nix" | head -n 1)
    channel=${channel:-nixos-unstable}
    case $(uname -m) in
        x86_64) arch=x86_64 ;;
        aarch64 | arm64) arch=aarch64 ;;
        *) die "No NixOS ISO for $(uname -m); give one with --iso." ;;
    esac
    base=https://channels.nixos.org/$channel/latest-nixos-minimal-$arch-linux.iso
    sums=$(curl -fsSL --retry 3 "$base.sha256") || die "Couldn't reach $base.sha256 (offline?)."
    read -r sha name <<<"$sums"
    [[ $sha =~ ^[0-9a-f]{64}$ && $name == *.iso ]] || die "Unexpected checksum file at $base.sha256: $sums"
    as_user mkdir -p "$dir"
    ISO=$dir/$name
    if [[ -f $ISO ]] && sha256sum "$ISO" | grep -q "^$sha "; then
        echo "==> $name already downloaded"
        return 0
    fi
    echo "==> Downloading $name (~1.5 GB) from $channel"
    as_user curl -fL --retry 3 --progress-bar -o "$ISO.part" "$base" || die "The download failed; run this again to retry."
    echo "==> Checking its checksum"
    sha256sum "$ISO.part" | grep -q "^$sha " || {
        rm -f "$ISO.part"
        die "The download doesn't match its SHA-256; run this again to download it once more."
    }
    mv "$ISO.part" "$ISO"
    for old in "$dir"/nixos-minimal-*.iso; do
        if [[ $old != "$ISO" ]]; then rm -f "$old"; fi
    done
}

# --- What NIXCFG holds ---

# fill_config DIR [SECRETS] — the repo in DIR/succubi-os, with the age key,
# and a personal-secrets/ folder: DIR's own, or a copy of SECRETS.
fill_config() {
    local dest=$1 secrets=${2-$1/personal-secrets} entry old=$1/nixos
    # A stick or a folder made while the copy was still called nixos/ has
    # it under that name. Left there, fresh-install.sh would find two
    # copies and ask which: it takes the new name, or goes when a copy
    # under the new one is there too. Only a copy of the repo, and never
    # the repo this runs from.
    if [[ -f $old/fresh-install.sh && -f $old/flake.nix && ! $old -ef $REPO ]]; then
        if [[ -e $dest/succubi-os ]]; then
            rm -rf "$old"
        else
            mv "$old" "$dest"/succubi-os
        fi
        echo "    nixos/, the copy's folder under its old name, is succubi-os/ now."
    fi
    # FAT keeps no permissions or symlinks: no `result` links (and no modes;
    # fresh-install.sh restores them from git). A refresh leaves no stale
    # files behind.
    if command -v rsync >/dev/null; then
        rsync -rt --delete --exclude /result --exclude '/result-*' "$REPO"/ "$dest"/succubi-os/
    else
        rm -rf "$dest"/succubi-os
        mkdir -p "$dest"/succubi-os
        for entry in "$REPO"/* "$REPO"/.[!.]*; do
            case ${entry##*/} in result | result-*) continue ;; esac
            if [[ -e $entry ]]; then cp -r --no-preserve=mode,ownership "$entry" "$dest"/succubi-os/; fi
        done
    fi
    if ((WITH_KEY)); then
        if [[ -f $KEY ]]; then
            cp "$KEY" "$dest"/succubi-os/key.txt
            echo "    Age key copied (succubi-os/key.txt): keep it safe, anyone holding it can read the secrets."
        else
            warn "No $KEY here, so it goes without the age key (--key FILE gives one)."
        fi
    fi
    personal_secrets "$secrets"
    if [[ $secrets != "$dest/personal-secrets" ]]; then
        rm -rf "$dest"/personal-secrets
        cp -r "$secrets" "$dest"/personal-secrets
    fi
    echo "    $(du -sh "$dest"/succubi-os | cut -f1) of config."
}

# personal_secrets DIR — where the tokens of whoever the machine is for get
# collected, by hand, before the old system goes: fresh-install.sh carries
# them into the new home, for `secrets init` there. Next to succubi-os/, not
# in it: a refresh never deletes them, and they never become part of
# ~/succubi-os. What's already in them is kept.
personal_secrets() {
    local dir=$1 name filled=''
    mkdir -p "$dir"
    cp "$REPO"/installer/personal-secrets-README.txt "$dir"/README.txt
    for name in env npmrc; do
        if [[ -s $dir/$name ]]; then
            filled+=" $name"
        else
            : >"$dir/$name"
        fi
    done
    if [[ -n $filled ]]; then echo "    personal-secrets/ holds:$filled (in plain text)."; fi
}

# --- A virtual machine: two ISOs, no stick ---

# make_disc DIR — an ISO image of DIR on stdout, labelled NIXCFG (what
# fresh-install.sh and the `fresh-install` command look for on a disc),
# with Rock Ridge for the file names.
make_disc() {
    local dir=$1 tool
    for tool in xorriso genisoimage mkisofs; do
        command -v "$tool" >/dev/null || continue
        case $tool in
            xorriso) xorriso -as mkisofs -quiet -R -V NIXCFG -o - "$dir" ;;
            *) "$tool" -quiet -R -V NIXCFG "$dir" ;;
        esac
        return
    done
    [[ -n $NIX ]] || die "Making nixcfg.iso takes xorriso (or genisoimage): install it with the package manager."
    # `nix shell`, not `nix run`: the package's main program is osirrox,
    # xorriso's read-only mode.
    nix_cmd shell --inputs-from "path:$REPO" nixpkgs#xorriso -c xorriso -as mkisofs -quiet -R -V NIXCFG -o - "$dir"
}

# out_dir DIR — DIR, made and absolute, as long as it's outside the repo
# (which gets copied into it, and would then hold its own copy).
out_dir() {
    local dir
    dir=$(realpath -m "$1")
    case $dir/ in "$REPO"/*) die "$dir is inside the repo, which gets copied into it: pick a folder outside $REPO." ;; esac
    as_user mkdir -p "$dir"
    printf '%s\n' "$dir"
}

# iso_into DIR — the installer ISO in DIR (built, downloaded or given), or
# with --config-only the one already there. Sets ISO_NAME.
iso_into() {
    local dir=$1
    if ((CONFIG_ONLY)); then
        ISO_NAME=$(find "$dir" -maxdepth 1 -name '*.iso' ! -name nixcfg.iso -printf '%f\n' | head -n 1)
        return 0
    fi
    get_iso "$dir"
    ISO_NAME=${ISO##*/}
    if [[ $(dirname "$ISO") != "$dir" ]]; then
        echo "==> Copying $ISO_NAME to $dir"
        as_user cp --reflink=auto --no-preserve=mode "$ISO" "$dir/$ISO_NAME"
    fi
}

# The user who ran sudo, to own what's written for them.
OWNER=''
if ((EUID == 0)) && [[ -n ${SUDO_USER-} && $SUDO_USER != root ]]; then OWNER=$SUDO_USER; fi

prepare_vm() {
    local out stage iso_name owner=$OWNER
    VM_DIR=$(out_dir "$VM_DIR")
    iso_into "$VM_DIR"
    iso_name=$ISO_NAME

    echo "==> Making nixcfg.iso"
    stage=$(mktemp -d)
    # shellcheck disable=SC2064 # $stage is meant to expand now
    trap "rm -rf '$stage' '$stage.log'" EXIT
    # personal-secrets/ stays next to the ISOs, to fill in before a refresh.
    fill_config "$stage" "$VM_DIR"/personal-secrets
    if [[ -n $owner ]]; then
        chown -R "$owner": "$VM_DIR"/personal-secrets
        # For the xorriso nix runs as the user, when there's no other.
        chown -R "$owner": "$stage"
    fi
    out=$VM_DIR/nixcfg.iso
    # With the key in it, the disc is as sensitive as the key: the user's
    # only. Its tool's chatter only shows when it fails.
    rm -f "$out" "$stage.log"
    if ! (umask 077 && make_disc "$stage" >"$out" 2>"$stage.log") || [[ ! -s $out ]]; then
        cat "$stage.log" >&2
        rm -f "$out" "$stage.log"
        die "Making nixcfg.iso failed."
    fi
    rm -f "$stage.log"
    if [[ -n $owner ]]; then chown "$owner": "$out"; fi

    echo
    ls -lh "$VM_DIR"/*.iso
    echo
    echo "Done. Make a VM with UEFI firmware (Hyper-V: generation 2, Secure Boot off;"
    echo "VirtualBox: Enable EFI; virt-manager: OVMF), 8 GB of RAM or more and a disk"
    echo "of 64 GB or more, with two CD/DVD drives: ${iso_name:-the installer ISO} first,"
    echo "nixcfg.iso second. Boot it, then run:"
    if [[ $iso_name == succubios-installer* ]]; then
        echo "  sudo fresh-install"
    else
        echo "  sudo mount -o ro /dev/disk/by-label/NIXCFG /mnt && sudo bash /mnt/succubi-os/fresh-install.sh"
    fi
    echo "After changing the repo: bash $0 --vm $VM_DIR --config-only"
}

# --- Files in a folder, to put on sticks by other means ---

prepare_folder() {
    FOLDER=$(out_dir "$FOLDER")
    iso_into "$FOLDER"
    echo "==> Copying the repo"
    fill_config "$FOLDER"
    if [[ -f $FOLDER/succubi-os/key.txt ]]; then chmod 600 "$FOLDER"/succubi-os/key.txt; fi
    if [[ -n $OWNER ]]; then chown -R "$OWNER": "$FOLDER"/succubi-os "$FOLDER"/personal-secrets; fi

    echo
    ls -lh "$FOLDER"
    echo
    echo "Done. To install from it:"
    echo "  1. Write ${ISO_NAME:-the installer ISO} to a stick, with any tool that"
    echo "     writes ISOs: dd, GNOME Disks, balenaEtcher, Rufus (in DD mode)."
    echo "  2. Copy succubi-os/ and personal-secrets/ to the top of a second stick, FAT32 or exFAT,"
    echo "     labelled NIXCFG$( [[ -f $FOLDER/succubi-os/key.txt ]] && echo ' (succubi-os/key.txt is the age key: keep it safe)')."
    echo "  3. Boot the first stick (UEFI) with both plugged in, then run:"
    if [[ $ISO_NAME == succubios-installer* ]]; then
        echo "       sudo fresh-install"
    else
        echo "       sudo mount -o ro /dev/disk/by-label/NIXCFG /mnt && sudo bash /mnt/succubi-os/fresh-install.sh"
    fi
    echo "After changing the repo: bash $0 --folder $FOLDER --config-only"
}

if [[ -n $VM_DIR ]]; then
    prepare_vm
    exit 0
fi
if [[ -n $FOLDER ]]; then
    prepare_folder
    exit 0
fi

# --- The stick ---

need lsblk sfdisk partx blockdev udevadm mkfs.vfat cmp

# USB or removable whole disks: "path<TAB>size model".
candidates() {
    local name type rm tran
    # TRAN last: it's the column that can be empty.
    while read -r name type rm tran; do
        [[ $type == disk && ($tran == usb || $rm == 1) ]] || continue
        case ${name##*/} in zram* | loop* | sr*) continue ;; esac
        printf '%s\t%s\n' "$name" "$(lsblk -dno SIZE,MODEL "$name" | xargs)"
    done < <(lsblk -dnpo NAME,TYPE,RM,TRAN)
}

if [[ -z $DEV ]]; then
    mapfile -t sticks < <(candidates)
    ((${#sticks[@]})) || die "No USB stick found."
    if ((${#sticks[@]} == 1)); then
        choice=1
    else
        for i in "${!sticks[@]}"; do printf '  %d) %s  %s\n' $((i + 1)) "${sticks[i]%%$'\t'*}" "${sticks[i]#*$'\t'}"; done
        read -rp "Which one? " choice
        if [[ ! $choice =~ ^[0-9]+$ ]] || ((choice < 1 || choice > ${#sticks[@]})); then die "No such stick."; fi
    fi
    DEV=${sticks[choice - 1]%%$'\t'*}
fi
DEV=$(readlink -f "$DEV")
[[ -b $DEV && $(lsblk -dno TYPE "$DEV") == disk ]] || die "$DEV isn't a whole disk."
# Never a disk the running system uses: only mounts where sticks get
# mounted (the desktop's automount, or by hand) are fine.
while read -r mountpoint; do
    [[ -z $mountpoint || $mountpoint =~ ^(/run/media|/media|/mnt)(/|$) ]] ||
        die "$DEV has $mountpoint mounted; refusing."
done < <(lsblk -nro MOUNTPOINT "$DEV")
[[ $(blockdev --getss "$DEV") == 512 ]] || die "$DEV has $(blockdev --getss "$DEV")-byte sectors; the ISO's partition table assumes 512."
DESC="$(lsblk -dno SIZE,MODEL "$DEV" | xargs)"

unmount_all() {
    local mountpoint
    while read -r mountpoint; do
        [[ -z $mountpoint ]] || umount "$(printf '%b' "$mountpoint")"
    done < <(lsblk -nro MOUNTPOINT "$DEV" | sort -r)
}

# Puts the repo and the key on a NIXCFG partition.
copy_config() {
    local part=$1 mnt
    mnt=$(mktemp -d)
    mount "$part" "$mnt"
    fill_config "$mnt"
    sync
    umount "$mnt"
    rmdir "$mnt"
}

if ((CONFIG_ONLY)); then
    part=$(lsblk -nrpo NAME,LABEL "$DEV" | awk '$2 == "NIXCFG" { print $1; exit }')
    [[ -n $part ]] || die "$DEV has no NIXCFG partition; make the stick without --config-only first."
    echo "==> Refreshing NIXCFG ($part) on $DEV ($DESC)"
    unmount_all
    copy_config "$part"
    echo "Done."
    exit 0
fi

# Downloads are kept for the next stick, in the user's cache.
# shellcheck disable=SC2016 # expanded by the user's shell, not this one
cache=$(as_user bash -c 'echo "${XDG_CACHE_HOME:-$HOME/.cache}"')/nixos-installer
get_iso "$cache"
iso_bytes=$(stat -c %s "$ISO")
stick_bytes=$(lsblk -dnbo SIZE "$DEV")
# NIXCFG starts at the first MiB boundary after the ISO and takes the rest.
# shellcheck disable=SC2017 # rounding up to whole MiB is the point
start=$(((iso_bytes + 1048575) / 1048576 * 2048))
config_mib=$(((stick_bytes / 512 - start) / 2048))
((config_mib >= MIN_CONFIG_MIB)) ||
    die "$DEV ($DESC) is too small: the ISO takes $((iso_bytes / 1048576)) MiB and NIXCFG needs at least $MIN_CONFIG_MIB MiB more."

echo
lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINTS "$DEV"
echo
echo "Will write ${ISO##*/} ($((iso_bytes / 1048576)) MiB), then NIXCFG with the repo$( ((WITH_KEY)) && [[ -f $KEY ]] && echo ' and the age key') ($((config_mib / 1024)) GiB)."
read -rp "EVERYTHING ON $DEV ($DESC) WILL BE ERASED. Type YES: " answer
[[ $answer == YES ]] || die "Aborted; nothing written."

echo "==> Unmounting"
unmount_all

echo "==> Writing the ISO"
dd if="$ISO" of="$DEV" bs=4M conv=fsync status=progress
sync

echo "==> Adding NIXCFG after it"
# A stick made before still has the old NIXCFG's filesystem where the new
# one goes (writing the ISO doesn't reach that far): clear its first MiB —
# boot sector and backup — so nothing stale is left for sfdisk to warn about
# or anything to mistake for a filesystem before it's formatted.
dd if=/dev/zero of="$DEV" bs=1M seek=$((start / 2048)) count=1 conv=fsync status=none
echo "start=$start, type=c" | sfdisk --quiet --append --no-reread "$DEV"
partx -u "$DEV" 2>/dev/null || partx -a "$DEV"
udevadm settle
# The new partition: the one starting where it was put (sda3, mmcblk0p3, ...).
part=''
for sys in /sys/class/block/"${DEV##*/}"/"${DEV##*/}"*; do
    if [[ $(cat "$sys/start" 2>/dev/null) == "$start" ]]; then part=/dev/${sys##*/}; fi
done
[[ -b $part ]] || die "The new partition didn't show up; unplug the stick, plug it back in and run: sudo bash $0 --config-only $DEV (after making NIXCFG by hand)."
unmount_all # a desktop may automount the ISO's partitions right away
mkfs.vfat -F 32 -n NIXCFG "$part" >/dev/null

echo "==> Copying the repo"
copy_config "$part"

echo "==> Reading the ISO part back from the stick (all but the partition table, which now lists NIXCFG too)"
# Straight from the stick (iflag=direct): a plain read gets what the kernel
# still holds in memory from writing it, which matches even when the stick
# lost the writes — as failing and fake-capacity sticks do.
blockdev --flushbufs "$DEV"
cmp -i 512 -n $((iso_bytes - 512)) "$ISO" <(dd if="$DEV" bs=4M iflag=direct,count_bytes count="$iso_bytes" status=none) ||
    die "The stick doesn't hold what was written to it: it's likely failing (or not the size it claims). Try another stick."
echo "    Written correctly."

lsblk -o NAME,SIZE,FSTYPE,LABEL "$DEV"
echo
echo "Done. Boot the machine from the stick (UEFI), then run:"
if [[ ${ISO##*/} == succubios-installer* ]]; then
    echo "  sudo fresh-install"
else
    # A stock ISO has no fresh-install command, and holds the stick's whole
    # disk while running, so NIXCFG only mounts through a loop device over
    # that disk, at the partition's offset.
    echo "  sudo bash -c 'p=\$(blkid -L NIXCFG); n=\${p##*/}; d=\$(basename \$(readlink -f /sys/class/block/\$n/..)); mount -o ro,loop,offset=\$((512 * \$(cat /sys/class/block/\$n/start))) /dev/\$d /mnt'"
    echo "  sudo bash /mnt/succubi-os/fresh-install.sh"
fi
