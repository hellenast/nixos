# For the tests of what fresh-install.sh does to a machine (the
# fresh-install-*.bats files that `load system`): a made-up machine for
# it to run on.
#
# The installer reads the machine it's on from fixed places (/proc, /sys,
# /dev/disk), asks whether it's root and whether there's a terminal, and
# installs to /mnt. `installer_copy` makes a copy that looks for all of
# those under $ROOTFS instead, and takes $FAKE_EUID and $FAKE_TTY for the
# two questions: the same lines otherwise, at the same line numbers, and
# with none of the three set, the same script. `fake_machine` makes the
# $ROOTFS it runs on and the stand-ins for the commands it calls
# (fakes.bash says how a test sets what they find and do).

# installer_copy: prints the copy's path.
installer_copy() {
    local copy=$T/fresh-install.sh
    # For the coverage report (tests/coverage.sh): the one file its lines
    # are counted in.
    if [[ -n ${COVERAGE_SRC-} ]]; then copy=$COVERAGE_SRC/fresh-install.sh; fi
    # shellcheck disable=SC2016 # ${ROOTFS-} and the rest go into the copy as they are
    sed -E \
        -e 's#/proc/(meminfo|swaps|net/dev|cpuinfo|self/maps)#${ROOTFS-}/proc/\1#g' \
        -e 's# /etc/zoneinfo/# ${ROOTFS-}/etc/zoneinfo/#' \
        -e 's#/sys/#${ROOTFS-}/sys/#g' \
        -e 's#/dev/disk/by-#${ROOTFS-}/dev/disk/by-#g' \
        -e 's#"/dev/\$#"${ROOTFS-}/dev/$#g' \
        -e 's#-b /dev/\$disk#-e ${ROOTFS-}/dev/$disk#' \
        -e 's#! -b \$want#! -e $want#' \
        -e 's#\bEUID\b#${FAKE_EUID-$EUID}#g' \
        -e 's#\[\[ ! -t 0 \]\]#[[ -z ${FAKE_TTY-} \&\& ! -t 0 ]]#' \
        -e 's#\[\[ -t 1 \]\]#[[ -n ${FAKE_TTY-} || -t 1 ]]#' \
        -e 's#^( *)WORK=/root/#\1WORK=${ROOTFS-}/root/#' \
        -e 's#^( *)SCAN_ROOT=/run/#\1SCAN_ROOT=${ROOTFS-}/run/#' \
        -e 's#^TARGET=/mnt$#TARGET=${ROOTFS-}/mnt#' \
        -e 's#=\(/etc/NetworkManager#=(${ROOTFS-}/etc/NetworkManager#' \
        -e 's#AGE_KEYGEN=\$out/bin#AGE_KEYGEN=${ROOTFS-}$out/bin#' \
        "${FRESH_INSTALL_SOURCE:-$FRESH_INSTALL}" >"$T/fresh-install.sh.new"
    [[ $(wc -l <"$T/fresh-install.sh.new") == "$(wc -l <"${FRESH_INSTALL_SOURCE:-$FRESH_INSTALL}")" ]] || return 1
    mv "$T/fresh-install.sh.new" "$copy"
    printf '%s\n' "$copy"
}

# The commands with a stand-in. `rm "$STUBS/NAME"` for a machine without one.
FAKES=(
    lsblk findmnt mountpoint mount umount nix install ssh-keygen chpasswd mkpasswd nixos-install nproc tty
    curl nmcli smartctl modprobe zramctl mkswap swapon swapoff loadkeys nixos-generate-config nixos-enter
    chown efibootmgr reboot sync cryptsetup journalctl fsck.vfat mkfs.vfat df ip sleep tput script
)

# A desktop with 32 GB of RAM and an AMD CPU, booted in UEFI mode, online,
# with nothing mounted and no disks until the test says ($T/disks). Its
# ISO knows a few time zones, and its glibc (the one /proc/self/maps says
# is loaded) a few languages.
fake_machine() {
    local name
    export ROOTFS=$T/rootfs FAKE_EUID=0 REAL_PATH=$PATH
    export TARGET=$ROOTFS/mnt WORK=$T/work
    mkdir -p "$ROOTFS"/{proc/net,proc/self,etc/zoneinfo,nix/store/glibc/share/i18n/locales,sys/firmware/efi,sys/class/power_supply,sys/class/dmi/id,sys/class/drm,sys/class/block} \
        "$ROOTFS"/{sys/bus/pci/devices,dev/disk/by-id,dev/disk/by-path,etc/NetworkManager/system-connections,root,run,mnt} \
        "$T"/{fail,out,hook,devices} "$WORK"
    printf 'MemTotal:       33554432 kB\nMemAvailable:   12288000 kB\n' >"$ROOTFS/proc/meminfo"
    printf 'Filename\t\t\t\tType\t\tSize\t\tUsed\t\tPriority\n' >"$ROOTFS/proc/swaps"
    printf 'Inter-|   Receive\n face |bytes    packets\n    lo: 999 9\n  eth0: 2097152 10\n' >"$ROOTFS/proc/net/dev"
    printf 'processor\t: 0\nvendor_id\t: AuthenticAMD\n' >"$ROOTFS/proc/cpuinfo"
    cat >"$ROOTFS/etc/zoneinfo/tzdata.zi" <<'ZONES'
# version 2026a
R A 1963 o - D 15 0 1 S
Z America/Sao_Paulo -3:6:28 - LMT 1914
-3 B -03/-02
Z Europe/Lisbon -0:36:45 - LMT 1884
Z Europe/Paris 0:9:21 - LMT 1891 Mar 16
Z Asia/Tokyo 9:18:59 - LMT 1887 D 31 15u
Z Etc/UTC 0 - UTC
L America/Sao_Paulo Brazil/East
L Etc/UTC UTC
ZONES
    printf '55d0-55d1 r--p 00000000 00:1b 100    /bin/grep\n7f00-7f01 r-xp 00000000 00:1b 123    %s/nix/store/glibc/lib/libc.so.6\n7ffc-7ffd rw-p 00000000 00:00 0    [stack]\n' \
        "$ROOTFS" >"$ROOTFS/proc/self/maps"
    touch "$ROOTFS"/nix/store/glibc/share/i18n/locales/{en_US,pt_BR,pt_PT,de_DE,ca_ES@valencia,C,POSIX,i18n,translit_combining}
    echo 3 >"$ROOTFS/sys/class/dmi/id/chassis_type"
    echo 'Some Maker' >"$ROOTFS/sys/class/dmi/id/sys_vendor"
    : >"$T/disks"
    : >"$T/mounts"
    echo 100 >"$T/out/tput"
    for name in "${FAKES[@]}"; do
        stub "$name" "source '$BATS_TEST_DIRNAME/fakes.bash'; fake $name \"\$@\""
    done
    INSTALLER=$(installer_copy)
    export INSTALLER
}

# fails NAME STATUS...: the statuses NAME's next calls end with.
fails() {
    local name=$1
    shift
    printf '%s\n' "$@" >>"$T/fail/$name"
}

# calls [PATTERN]: the calls made so far (matching PATTERN), one per line.
calls() { grep -E -- "${1-.}" "$LOG/calls" 2>/dev/null || true; }

# sys CODE [ARGS]: runs CODE with the installer's functions loaded, on the
# made-up machine, as root. $ANSWERS is what gets typed, one line per
# question. $HIDE names commands the machine doesn't have (git, say),
# though the tests' own environment does.
sys() {
    local code=$1 path=$STUBS:$PATH name dir
    shift
    for name in ${HIDE-}; do
        rm -f "$STUBS/$name"
        while dir=$(PATH=$path command -v "$name") && [[ -n $dir ]]; do
            dir=${dir%/*}
            path=:$path:
            path=${path//:$dir:/:}
            path=${path#:}
            path=${path%:}
        done
    done
    PATH=$path run bash -c "source \"\$INSTALLER\"
        SRC_COPY=\$WORK/repo CONFIG_DIR=\$WORK/config
        $code" _ "$@" <<<"${ANSWERS-}"
}

# disk NAME TYPE PARENT SIZE BYTES MODEL TRAN HOTPLUG RM FSTYPE LABEL MOUNTPOINT PARTUUID:
# a block device of the machine ($T/disks), and a file for it where NAME
# is under $ROOTFS.
disk() {
    local IFS='|'
    echo "$*" >>"$T/disks"
    if [[ $1 == "$ROOTFS"/* ]]; then mkdir -p "${1%/*}" && : >"$1"; fi
}

# gpu ADDRESS VENDOR [boot]: a display controller at that PCI address.
gpu() {
    mkdir -p "$ROOTFS/sys/bus/pci/devices/$1"
    echo 0x030000 >"$ROOTFS/sys/bus/pci/devices/$1/class"
    echo "$2" >"$ROOTFS/sys/bus/pci/devices/$1/vendor"
    if [[ ${3-} == boot ]]; then echo 1; else echo 0; fi >"$ROOTFS/sys/bus/pci/devices/$1/boot_vga"
}

# repo DIR: a small copy of "this repo" in DIR: two machines (desk, a
# desktop; lap, a laptop with an ABNT2 keyboard), a few modules, and
# secrets encrypted for the key in $T/age-key.txt.
repo() {
    local dir=$1 host
    mkdir -p "$dir"/{modules/home,docs,secrets,hosts/desk,hosts/lap}
    echo '{ }' >"$dir/flake.nix"
    echo '{ }' >"$dir/flake.lock"
    echo 'echo hello' >"$dir/prepare-usb.sh"
    cat >"$dir/user.json" <<'JSON'
{
  "username": "tester",
  "userDescription": "Tester",
  "timeZone": "Europe/Lisbon",
  "defaultLocale": "en_US.UTF-8",
  "sshAuthorizedKeys": [
    "ssh-ed25519 AAAAdesktop tester@desk"
  ]
}
JSON
    cat >"$dir/variables.nix" <<'NIX'
let
  user = builtins.fromJSON (builtins.readFile ./user.json);
in
{
  inherit (user) username userDescription timeZone defaultLocale sshAuthorizedKeys;
  lowMemory = false;
}
NIX
    cat >"$dir/modules/default.nix" <<'NIX'
{ ... }: {
  imports = [
    # --- System ---
    ./system/disko.nix
    ./system/boot.nix
    ./system/base.nix
    ./system/secrets.nix
    # --- Network ---
    ./network/protonvpn.nix
    # --- Desktop ---
    ./desktop/flatpak.nix
    ./apps/amazfit.nix
    # --- Gaming ---
    ./gaming/steam.nix
    ./gaming/vr.nix
  ];
}
NIX
    cat >"$dir/modules/home/default.nix" <<'NIX'
{ ... }: {
  imports = [
    ./hyprland.nix
    ./apps/zen.nix
  ];
}
NIX
    cat >"$dir/docs/modules.md" <<'MD'
## `gaming/`

- **`steam.nix`** — Steam, with [Proton](https://example.org).
- **`vr.nix`** — VR streaming.
MD
    if [[ ! -f $T/age-key.txt ]]; then age-keygen -o "$T/age-key.txt" 2>/dev/null; fi
    printf 'secret: ENC[...]\nsops:\n    age:\n        - recipient: %s\n' "$(age-keygen -y "$T/age-key.txt")" >"$dir/secrets/secrets.yaml"
    cat >"$dir/hosts/desk/variables.nix" <<'NIX'
# desk: the desktop.
# Its second line.
{
  isLaptop = false;
  vendor = "";
  cpu = "amd";
  gpus = [ "amd" ];
  gpuBusIds = { };
  disk = "/dev/disk/by-id/nvme-OLD_DISK";
  sshHostKey = null;
  consoleKeyMap = "us";
  keyboardLayout = "us";
  keyboardVariant = "intl";
  keyboardModel = "";
  monitors = [ { output = "DP-1"; } { output = "HDMI-A-1"; } ];
  disabledModules = [ ];
}
NIX
    cat >"$dir/hosts/lap/variables.nix" <<'NIX'
{
  isLaptop = true;
  vendor = "asus";
  cpu = "intel";
  gpus = [ "intel" ];
  gpuBusIds = { };
  disk = "/dev/disk/by-id/nvme-LAPTOP_DISK";
  sshHostKey = null;
  consoleKeyMap = "br-abnt2";
  keyboardLayout = "br";
  keyboardVariant = "";
  keyboardModel = "abnt2";
  monitors = [ { output = "eDP-1"; } ];
  disabledModules = [
    # VR needs a real GPU
    "gaming/vr.nix"
  ];
}
NIX
    for host in desk lap; do
        printf '# Placeholder\n{ }\n' >"$dir/hosts/$host/hardware-configuration.nix"
    done
}

# config: the repo, as copy_source leaves it for the steps after: the
# whole copy in $WORK/repo and the one that's patched in $WORK/config.
config() {
    rm -rf "$WORK/repo" "$WORK/config"
    repo "$WORK/repo"
    cp -r "$WORK/repo" "$WORK/config"
}

# The patched copy with no SSH keys in its user.json.
no_shared_keys() {
    jq '.sshAuthorizedKeys = []' "$WORK/config/user.json" >"$WORK/config/user.json.new"
    mv "$WORK/config/user.json.new" "$WORK/config/user.json"
}

# The machine's variables.nix in the patched copy.
variables() { cat "$WORK/config/hosts/$1/variables.nix"; }
