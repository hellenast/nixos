#!/usr/bin/env bash
# Makes a USB stick for installing SuccubiOS on a machine from scratch
# (docs/installing.md). Any stick with room for the ISO and a bit more:
#   partitions 1-2  the installer ISO (boots in UEFI and BIOS mode): the
#                   live one (installer/live.nix), the desktop itself to
#                   look around in, with a window that installs it, in
#                   minutes and without internet. With Nix around (NixOS or
#                   not) it's built here; without, or with --release, it's
#                   downloaded from the releases on GitHub. --minimal is the
#                   small text-only one instead, which downloads what it
#                   installs: built here (installer/iso.nix, with a
#                   `fresh-install` command), or without Nix, or with
#                   --download, NixOS's own. --iso writes another one.
#   partition 3     FAT32 "NIXCFG", the rest of the stick: what's yours. A
#                   config repo (the machines' own settings; ~/.succubi-os
#                   on a machine that runs SuccubiOS), working tree and
#                   .git, with its age key next to flake.nix, which the
#                   installer finds and installs from. Without one the stick
#                   installs a new machine, which gets a config of its own.
#                   And a personal-secrets/ folder, for collecting someone's
#                   own tokens before their old system is erased (its
#                   README). The OS itself isn't here: it comes with the ISO.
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
#   --config DIR   the config repo to put on it (default: ~/.succubi-os,
#                  when there is one)
#   --no-config    no config repo: for a new machine, with a new config
#   --iso FILE     write this ISO instead of building or downloading one
#   --release      download the live ISO from the releases instead of
#                  building it
#   --minimal      the small text-only ISO instead of the live one
#   --download     download NixOS's minimal ISO even with Nix around
#   --key FILE     the age key to put on it (default: /var/lib/sops-nix/key.txt)
#   --no-key       leave the age key off
#   --config-only  only refresh NIXCFG (config and key) on a stick made
#                  before, with --vm, only nixcfg.iso, and with --folder,
#                  only succubi-os/
#
# From anywhere with Nix, without a copy of the OS:
#   sudo nix run github:hellenast/succubi-os#prepare-usb -- [OPTIONS] [DEVICE]
# prepare-usb.ps1 does the same from Windows.
set -euo pipefail

# The OS: what the ISO is built from. Not what goes on NIXCFG.
REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
KEY=/var/lib/sops-nix/key.txt
MIN_CONFIG_MIB=256 # a config takes a few MiB; FAT32 wants some room anyway
# How an installer that doesn't have it gets the installer.
RUN_INSTALLER="sudo nix --extra-experimental-features 'nix-command flakes' run github:hellenast/succubi-os#fresh-install"

# Where the live ISO is published, in parts (.github/workflows/release-iso.yml):
# the release named after this version of the OS (VERSION, next to this
# script), which the workflow replaces each time it builds the ISO.
RELEASE_URL=${SUCCUBIOS_RELEASE_URL:-https://github.com/hellenast/succubi-os/releases/download/v$(cat "$REPO/VERSION" 2>/dev/null || true)}

ISO='' DOWNLOAD=0 RELEASE=0 MINIMAL=0 WITH_KEY=1 CONFIG_ONLY=0 DEV='' VM_DIR='' FOLDER=''
CONFIG='' WITH_CONFIG=1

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
        --release) RELEASE=1 ;;
        --minimal) MINIMAL=1 ;;
        --key)
            KEY=${2-}
            [[ -f $KEY ]] || die "--key needs the age key's file."
            KEY=$(realpath "$KEY")
            shift
            ;;
        --no-key) WITH_KEY=0 ;;
        --config)
            CONFIG=${2-}
            [[ -d $CONFIG ]] || die "--config needs the config repo's folder."
            CONFIG=$(realpath "$CONFIG")
            shift
            ;;
        --no-config) WITH_CONFIG=0 ;;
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
[[ -f $REPO/flake.nix && -f $REPO/installer/personal-secrets-README.txt ]] || die "$REPO doesn't look like SuccubiOS."
((WITH_CONFIG)) || [[ -z $CONFIG ]] || die "--config and --no-config: pick one."
[[ -z $VM_DIR || -z $FOLDER ]] || die "--vm and --folder are two different things: pick one."
[[ -z $VM_DIR$FOLDER || -z $DEV ]] || die "--vm and --folder write no stick: leave out $DEV."
if [[ -z $VM_DIR$FOLDER ]] && ((EUID != 0)); then die "Run it as root: sudo bash prepare-usb.sh"; fi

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

# is_config DIR — DIR is a config repo: a flake with SuccubiOS as an input
# and machines in hosts/ (fresh-install.sh looks for the same). Not the OS
# itself, which has the installer in it.
is_config() {
    [[ -f $1/flake.nix && -d $1/hosts && ! -f $1/fresh-install.sh ]] && grep -q 'succubi-os' "$1/flake.nix" 2>/dev/null
}
# is_os_copy DIR — DIR is a copy of the OS, as sticks held one when the
# machines lived inside it.
is_os_copy() { [[ -f $1/flake.nix && -f $1/fresh-install.sh ]]; }

# The config repo that goes along: the one given, or the one of whoever
# runs this. None is fine: the stick then installs a new machine.
if ((WITH_CONFIG)); then
    if [[ -n $CONFIG ]]; then
        is_config "$CONFIG" || die "$CONFIG isn't a config repo (a flake.nix with succubi-os as an input, next to hosts/)."
    else
        # shellcheck disable=SC2016 # expanded by the user's shell, not this one
        own=$(as_user bash -c 'echo "$HOME"')/.succubi-os
        if is_config "$own"; then CONFIG=$own; fi
    fi
fi
if [[ -z $CONFIG ]]; then WITH_KEY=0; fi
if ((CONFIG_ONLY)) && [[ -z $CONFIG ]]; then
    die "Nothing to refresh: no config repo$( ((WITH_CONFIG)) && echo " in ~/.succubi-os (--config DIR gives one)")."
fi
if ((WITH_KEY)) && [[ -e $KEY && ! -r $KEY ]]; then
    die "Can't read the age key ($KEY) without root: sudo bash prepare-usb.sh ..., or --no-key to go without it."
fi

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

# What the stick boots: a given ISO, the OS's own build, or NixOS's.
# Sets ISO.
get_iso() {
    if [[ -n $ISO ]]; then return 0; fi
    local out isos attr=installer-iso
    if ((RELEASE)); then
        download_release "$1" || die "Couldn't get the live ISO from $RELEASE_URL (offline, or none published yet). Without --release it's built here."
    elif [[ -n $NIX ]] && ((!DOWNLOAD)); then
        if ((MINIMAL)); then
            attr=installer-iso-minimal
            echo "==> Building the minimal installer ISO from $REPO (the first time: ~75 MiB of downloads, a few minutes)"
        else
            echo "==> Building the live ISO from $REPO: the whole desktop, and an ISO of about 6 GiB. What"
            echo "    this machine's own system doesn't already have is downloaded (up to some 15 GiB), and"
            echo "    packing it takes ten minutes or so. --release downloads it ready-made; --minimal builds"
            echo "    the small text-only one."
        fi
        out=$(nix_cmd build --no-link --print-out-paths "path:$REPO#$attr")
        isos=("${out%%$'\n'*}"/iso/*.iso)
        ISO=${isos[0]}
        [[ -f $ISO ]] || die "The build produced no ISO."
    elif ((MINIMAL || DOWNLOAD)); then
        if [[ -z $NIX ]]; then echo "==> No Nix here, so NixOS's own installer ISO it is (it downloads the installer when asked to)"; fi
        download_iso "$1"
    elif ! download_release "$1"; then
        echo "==> No live ISO to download from $RELEASE_URL (offline, or none published yet):"
        echo "    NixOS's own installer ISO it is (text only; it downloads the installer when asked to)"
        download_iso "$1"
    fi
}

# download_release DIR — the live ISO, from the OS's releases on
# GitHub, into DIR. A release's files can't be larger than 2 GiB, so it's
# there in parts, with a list of them and their SHA-256 (the ISO's own
# first): each part is checked, then the whole. One already there with
# the right checksum is reused, and so are parts a run that stopped left.
# Fails, with nothing said, when there's no list to download.
download_release() {
    local dir=$1 name=succubios-live-x86_64-linux.iso list sha part part_sha
    local -a parts=()
    need curl sha256sum
    [[ $(uname -m) == x86_64 ]] || return 1
    list=$(curl -fsSL --retry 3 "$RELEASE_URL/$name.sha256" 2>/dev/null) || return 1
    sha=$(awk -v name="$name" '$2 == name { print $1 }' <<<"$list")
    [[ $sha =~ ^[0-9a-f]{64}$ ]] || die "Unexpected list of parts at $RELEASE_URL/$name.sha256."
    as_user mkdir -p "$dir"
    ISO=$dir/$name
    if [[ -f $ISO ]] && sha256sum "$ISO" | grep -q "^$sha "; then
        echo "==> $name already downloaded"
        return 0
    fi
    while read -r part_sha part; do
        [[ $part == "$name".part* && $part_sha =~ ^[0-9a-f]{64}$ ]] || continue
        parts+=("$dir/$part")
        if [[ -f $dir/$part ]] && sha256sum "$dir/$part" | grep -q "^$part_sha "; then continue; fi
        echo "==> Downloading $part"
        as_user curl -fL --retry 3 --progress-bar -o "$dir/$part.tmp" "$RELEASE_URL/$part" || die "The download failed; run this again to carry on."
        sha256sum "$dir/$part.tmp" | grep -q "^$part_sha " || {
            rm -f "$dir/$part.tmp"
            die "$part doesn't match its SHA-256; run this again to download it once more."
        }
        mv "$dir/$part.tmp" "$dir/$part"
    done <<<"$list"
    ((${#parts[@]})) || die "The list at $RELEASE_URL/$name.sha256 names no parts."
    echo "==> Joining the ${#parts[@]} parts"
    # shellcheck disable=SC2016 # expanded by the shell it starts, not this one
    as_user bash -c 'out=$1; shift; cat "$@" >"$out.part"' _ "$ISO" "${parts[@]}"
    sha256sum "$ISO.part" | grep -q "^$sha " || {
        rm -f "$ISO.part"
        die "The joined ISO doesn't match its SHA-256; run this again."
    }
    mv "$ISO.part" "$ISO"
    rm -f "${parts[@]}"
}

# how_to_start ISO_NAME INDENT — what to do once the stick (or the VM) has
# started from that ISO.
how_to_start() {
    case $1 in
        succubios-live*)
            echo "$2The desktop starts, with a window to install it from (also in the launcher:"
            echo "$2Install SuccubiOS). In a terminal, \`sudo fresh-install\` asks the same."
            ;;
        succubios-installer*) echo "$2  sudo fresh-install" ;;
        *) return 1 ;;
    esac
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

# fill_config DIR [SECRETS] — the config repo in DIR/succubi-os, with the
# age key, and a personal-secrets/ folder: DIR's own, or a copy of SECRETS.
# Without a config repo, only the folder.
ON_STICK=0 # DIR is the stick's NIXCFG, where nothing else lives
fill_config() {
    local dest=$1 secrets=${2-$1/personal-secrets} entry old name
    # A stick made while the machines lived inside the OS holds a copy of
    # the OS, in succubi-os/ (or nixos/, its name before that). The ISO
    # brings the OS now, and the installer would only say it found a copy it
    # doesn't use: off the stick it goes. In a folder it could as well be
    # someone's own checkout: it stays, and when it's where the config's
    # copy goes, it's theirs to move.
    for name in nixos succubi-os; do
        old=$dest/$name
        is_os_copy "$old" || continue
        if ((ON_STICK)); then
            rm -rf "$old"
            echo "    $name/ held a copy of the OS, from when the machines lived inside it: removed (the ISO brings the OS)."
        elif [[ $name == succubi-os && -n $CONFIG ]]; then
            die "$old, where the config's copy goes, is a copy of the OS: move it away, or pick another folder."
        fi
    done
    if [[ -n $CONFIG ]]; then
        # FAT keeps no permissions or symlinks: no `result` links (and no
        # modes; the installer restores them from git). A refresh leaves no
        # stale files behind.
        if command -v rsync >/dev/null; then
            rsync -rt --delete --exclude /result --exclude '/result-*' "$CONFIG"/ "$dest"/succubi-os/
        else
            rm -rf "$dest"/succubi-os
            mkdir -p "$dest"/succubi-os
            for entry in "$CONFIG"/* "$CONFIG"/.[!.]*; do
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
    elif is_config "$dest/succubi-os"; then
        echo "    No config repo to copy: the one already in succubi-os/ stays as it is."
    else
        echo "    No config repo$( ((WITH_CONFIG)) && echo " in ~/.succubi-os"): this installs a new machine, with a new config of its own (--config DIR puts one along)."
    fi
    personal_secrets "$secrets"
    if [[ $secrets != "$dest/personal-secrets" ]]; then
        rm -rf "$dest"/personal-secrets
        cp -r "$secrets" "$dest"/personal-secrets
    fi
    if [[ -n $CONFIG ]]; then echo "    $(du -sh "$dest"/succubi-os | cut -f1) of config, from $CONFIG."; fi
}

# personal_secrets DIR — where the tokens of whoever the machine is for get
# collected, by hand, before the old system goes: the installer carries
# them into the new home, for `secrets init` there. Next to succubi-os/, not
# in it: a refresh never deletes them, and they never become part of the
# config repo. What's already in them is kept.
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
# the installer looks for on a disc),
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

# out_dir DIR — DIR, made and absolute, as long as it's outside the OS and
# the config repo (which gets copied into it, and would then hold its own
# copy).
out_dir() {
    local dir repo
    dir=$(realpath -m "$1")
    for repo in "$REPO" ${CONFIG:+"$CONFIG"}; do
        case $dir/ in "$repo"/*) die "$dir is inside $repo: pick a folder outside it." ;; esac
    done
    if [[ -n $CONFIG && $dir/succubi-os -ef $CONFIG ]]; then
        die "$dir/succubi-os, where the config's copy goes, is the config repo itself: pick another folder."
    fi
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
    echo "nixcfg.iso second. Boot it, then:"
    if ! how_to_start "$iso_name" ""; then
        echo "  $RUN_INSTALLER"
    fi
    if [[ -n $CONFIG ]]; then echo "After changing the config: bash $0 --vm $VM_DIR --config-only"; fi
}

# --- Files in a folder, to put on sticks by other means ---

prepare_folder() {
    FOLDER=$(out_dir "$FOLDER")
    iso_into "$FOLDER"
    local folders=personal-secrets/
    echo "==> What NIXCFG holds"
    fill_config "$FOLDER"
    if [[ -f $FOLDER/succubi-os/key.txt ]]; then chmod 600 "$FOLDER"/succubi-os/key.txt; fi
    if [[ -d $FOLDER/succubi-os ]]; then folders="succubi-os/ and personal-secrets/"; fi
    if [[ -n $OWNER ]]; then
        chown -R "$OWNER": "$FOLDER"/personal-secrets
        if [[ -n $CONFIG ]]; then chown -R "$OWNER": "$FOLDER"/succubi-os; fi
    fi

    echo
    ls -lh "$FOLDER"
    echo
    echo "Done. To install from it:"
    echo "  1. Write ${ISO_NAME:-the installer ISO} to a stick, with any tool that"
    echo "     writes ISOs: dd, GNOME Disks, balenaEtcher, Rufus (in DD mode)."
    echo "  2. Copy $folders to the top of a second stick, FAT32 or exFAT,"
    echo "     labelled NIXCFG$( [[ -f $FOLDER/succubi-os/key.txt ]] && echo ' (succubi-os/key.txt is the age key: keep it safe)')."
    echo "  3. Boot the first stick (UEFI) with both plugged in, then:"
    if ! how_to_start "$ISO_NAME" "     "; then
        echo "       $RUN_INSTALLER"
    fi
    if [[ -n $CONFIG ]]; then echo "After changing the config: bash $0 --folder $FOLDER --config-only"; fi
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

# Puts the config and the key on a NIXCFG partition.
copy_config() {
    local part=$1 mnt
    mnt=$(mktemp -d)
    mount "$part" "$mnt"
    ON_STICK=1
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
if [[ -n $CONFIG ]]; then
    holds="the config ($CONFIG)$( ((WITH_KEY)) && [[ -f $KEY ]] && echo ' and its age key')"
else
    holds="no config (a new machine gets a new one)"
fi
echo "Will write ${ISO##*/} ($((iso_bytes / 1048576)) MiB), then NIXCFG with $holds ($((config_mib / 1024)) GiB)."
read -rp "EVERYTHING ON $DEV ($DESC) WILL BE ERASED. Type YES: " answer
[[ $answer == YES ]] || die "Aborted; nothing written."

echo "==> Unmounting"
unmount_all

echo "==> Writing the ISO"
dd if="$ISO" of="$DEV" bs=4M conv=fsync status=progress
sync
# The ISO's own partitions show up now, and a desktop may mount them.
udevadm settle
unmount_all

echo "==> Adding NIXCFG after it"
# A stick made before still has the old NIXCFG's filesystem where the new
# one goes (writing the ISO doesn't reach that far): clear its first MiB —
# boot sector and backup — so nothing stale is left for sfdisk to warn about
# or anything to mistake for a filesystem before it's formatted.
dd if=/dev/zero of="$DEV" bs=1M seek=$((start / 2048)) count=1 conv=fsync status=none
echo "start=$start, type=c" | sfdisk --quiet --append --no-reread "$DEV"
# The kernel only takes a changed table while nothing has the stick's
# partitions open, and right after the ISO is written something often
# does for a moment: udev reading the partitions that just appeared, a
# desktop mounting them. Then partx fails with "Device or resource busy"
# and the new partition isn't there. So: wait for udev, unmount, ask
# again, a few times, and go by whether the partition showed up, not by
# what partx returned (it also fails over the two that were there already).
# The new partition: the one starting where it was put (sda3, mmcblk0p3, ...).
part=''
for _ in 1 2 3 4 5 6; do
    udevadm settle
    unmount_all
    partx -u "$DEV" 2>/dev/null || partx -a "$DEV" 2>/dev/null || true
    udevadm settle
    for sys in /sys/class/block/"${DEV##*/}"/"${DEV##*/}"*; do
        if [[ $(cat "$sys/start" 2>/dev/null) == "$start" ]]; then part=/dev/${sys##*/}; fi
    done
    [[ -z $part ]] || break
    sleep 2
done
[[ -b $part ]] || die "The new partition didn't show up; unplug the stick, plug it back in and run: sudo bash $0 --config-only $DEV (after making NIXCFG by hand)."
unmount_all # a desktop may automount the ISO's partitions right away
mkfs.vfat -F 32 -n NIXCFG "$part" >/dev/null

echo "==> Filling NIXCFG"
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
echo "Done. Boot the machine from the stick (UEFI), then:"
if ! how_to_start "${ISO##*/}" ""; then
    # A stock ISO has no fresh-install command: Nix fetches it, and it
    # finds NIXCFG on the stick by itself.
    echo "  $RUN_INSTALLER"
fi
