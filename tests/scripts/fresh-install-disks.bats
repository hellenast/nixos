#!/usr/bin/env bats
# fresh-install.sh and the machine's disks: what it shows of them, the
# stable path it picks for one, the disk question, and the read-only
# mounts it searches for the repo.

load helpers
load system

setup() {
    common_setup
    fake_machine
    D=$ROOTFS/dev
}

# The usual machine: an NVMe disk with the old system on it, and the
# stick the ISO was booted from (in use).
usual_disks() {
    disk "$D/nvme0n1" disk '' 931.5G 1000204886016 'Samsung SSD 980' nvme 0 0 '' '' '' ''
    disk "$D/nvme0n1p1" part "$D/nvme0n1" 512M 536870912 '' '' 0 0 vfat 'EFI' '' 1111-AAAA
    disk "$D/nvme0n1p2" part "$D/nvme0n1" 931G 999667000000 '' '' 0 0 crypto_LUKS '' '' 2222-BBBB
    disk "$D/sda" disk '' 14.9G 16000000000 'Cruzer Blade' usb 1 1 '' '' '' ''
    disk "$D/sda1" part "$D/sda" 14.9G 16000000000 '' '' 1 1 iso9660 'nixos-minimal' /iso ''
    disk "$D/zram0" disk '' 8G 8000000000 '' '' 0 0 '' '' '[SWAP]' ''
    disk "$D/loop0" disk '' 1G 1000000000 '' '' 0 0 squashfs '' '' ''
    ln -s "$D/nvme0n1" "$D/disk/by-id/nvme-Samsung_SSD_980_S123"
}

# The repo as a git repository "on the internet": git takes
# https://example.org/succubi-os.git from a folder here.
origin() {
    repo "$T/origin"
    git -C "$T/origin" init --quiet
    git -C "$T/origin" add -A
    git -C "$T/origin" commit --quiet -m first
    git config --global "url.file://$T/origin.insteadOf" https://example.org/succubi-os.git
}

# --- What it shows of a disk ----------------------------------------------

@test "lsblk_rows: one row per device, a separator between fields, escapes left in" {
    disk /dev/sdb disk '' 8G 8000000000 '' usb 1 1 '' '' '' ''
    disk /dev/sdb1 part /dev/sdb 8G 8000000000 '' '' 1 1 vfat 'MY STICK' '' ''
    sys 'lsblk_rows -n -o NAME,SIZE,FSTYPE,LABEL /dev/sdb | tr "$SEP" "|"; unescape "MY\x20STICK"'
    [ "$output" = $'/dev/sdb|8G||\n/dev/sdb1|8G|vfat|MY\\x20STICK\nMY STICK' ]
}

@test "disk_mounts: every mount point on the disk, spaces and all" {
    disk /dev/sdb disk '' 8G 8000000000 '' usb 1 1 '' '' '' ''
    disk /dev/sdb1 part /dev/sdb 4G 4000000000 '' '' 1 1 vfat '' '/run/media/my stick' ''
    disk /dev/sdb2 part /dev/sdb 4G 4000000000 '' '' 1 1 swap '' '[SWAP]' ''
    sys 'echo "[$(disk_mounts /dev/sdb)]"; echo "[$(disk_mounts /dev/none)]"'
    [ "$output" = $'[/run/media/my stick [SWAP]]\n[]' ]
}

@test "disk_contents: the partitions, their sizes, filesystems and labels" {
    usual_disks
    disk /dev/sdc disk '' 8G 8000000000 '' usb 1 1 ext4 'whole disk' '' ''
    disk /dev/sdd disk '' 8G 8000000000 '' usb 1 1 '' '' '' ''
    sys 'disk_contents "$1"; disk_contents /dev/sdc; disk_contents /dev/sdd' "$D/nvme0n1"
    [ "${lines[0]}" = "${D#/dev/}/nvme0n1p1 512M vfat \"EFI\" · ${D#/dev/}/nvme0n1p2 931G crypto_LUKS" ]
    [ "${lines[1]}" = 'sdc 8G ext4 "whole disk"' ]
    [ "${lines[2]}" = 'no partitions' ]
}

@test "disk_id: the model and serial link, not the WWN or EUI ones, nor a partition's" {
    : >"$D/nvme0n1"
    : >"$D/nvme0n1p1"
    ln -s "$D/nvme0n1" "$D/disk/by-id/nvme-eui.0025385"
    ln -s "$D/nvme0n1" "$D/disk/by-id/wwn-0x5002"
    ln -s "$D/nvme0n1" "$D/disk/by-id/nvme-Samsung_SSD_980_S123_1"
    ln -s "$D/nvme0n1" "$D/disk/by-id/nvme-Samsung_SSD_980_S123"
    ln -s "$D/nvme0n1p1" "$D/disk/by-id/nvme-Samsung_SSD_980_S123-part1"
    ln -s "$D/nvme0n1" "$D/disk/by-id/a-part1"
    sys 'disk_id "$1"' "$D/nvme0n1"
    [ "$output" = "$D/disk/by-id/nvme-Samsung_SSD_980_S123" ]
}

@test "disk_id: only a WWN link is still a by-id link" {
    : >"$D/sda"
    ln -s "$D/sda" "$D/disk/by-id/wwn-0x5002"
    sys 'disk_id "$1"' "$D/sda"
    [ "$output" = "$D/disk/by-id/wwn-0x5002" ]
}

@test "disk_id: no by-id link: the by-path one, and failing that the kernel's name" {
    : >"$D/vda"
    : >"$D/vdb"
    ln -s "$D/vda" "$D/disk/by-path/pci-0000:00:04.0-part1"
    ln -s "$D/vda" "$D/disk/by-path/pci-0000:00:04.0"
    sys 'disk_id "$1"; disk_id "$2"' "$D/vda" "$D/vdb"
    [ "$output" = "$D/disk/by-path/pci-0000:00:04.0"$'\n'"$D/vdb" ]
}

@test "disk_health: what SMART says, or nothing when it can't tell" {
    echo 'SMART overall-health self-assessment test result: PASSED' >"$T/out/smartctl.1"
    echo 'SMART Health Status: OK' >"$T/out/smartctl.2"
    echo 'SMART overall-health self-assessment test result: FAILED!' >"$T/out/smartctl.3"
    echo 'Unknown USB bridge' >"$T/out/smartctl.4"
    sys 'for n in 1 2 3 4; do echo "[$(disk_health /dev/sda)]"; done'
    [ "$output" = $'[passed]\n[passed]\n[FAILED]\n[]' ]
}

@test "disk_health: not asked without root, or without smartctl" {
    FAKE_EUID=1000 sys 'echo "[$(disk_health /dev/sda)]"'
    [ "$output" = '[]' ]
    HIDE=smartctl sys 'echo "[$(disk_health /dev/sda)]"'
    [ "$output" = '[]' ]
    [ -z "$(calls '^smartctl')" ]
}

# --- The disk question ------------------------------------------------------

@test "choose_disk: the only internal disk is the default; the machine's disk is set to its by-id path" {
    config
    usual_disks
    ANSWERS='' sys 'HOST=desk SOURCE_DISK=""; choose_disk; echo "DISK=$DISK ID=$DISK_ID DESC=$DISK_DESC"'
    [ "$status" -eq 0 ]
    [[ $output == *"in use: /iso"* ]]
    [[ $output == *" 1) $D/nvme0n1"* ]]
    [[ $output != *"zram0"* && $output != *"loop0"* ]]
    [[ $output == *"hosts/desk: disk = \"$D/disk/by-id/nvme-Samsung_SSD_980_S123\" (was /dev/disk/by-id/nvme-OLD_DISK)."* ]]
    [[ $output == *"DISK=$D/nvme0n1 ID=$D/disk/by-id/nvme-Samsung_SSD_980_S123 DESC=931.5G Samsung SSD 980, nvme"* ]]
    grep -qF "disk = \"$D/disk/by-id/nvme-Samsung_SSD_980_S123\";" <(variables desk)
}

@test "choose_disk: the machine's own disk is pointed out, and the one holding the config" {
    config
    usual_disks
    disk "$D/sdb" disk '' 500G 500000000000 '' sata 0 0 '' '' '' ''
    sed -i "s|disk = .*|disk = \"$D/disk/by-id/nvme-Samsung_SSD_980_S123\";|" "$WORK/config/hosts/desk/variables.nix"
    ANSWERS='' sys 'HOST=desk SOURCE_DISK=$1; choose_disk' "$D/nvme0n1"
    [ "$status" -eq 0 ]
    [[ $output == *"← desk's disk  (holds the config copy you picked)"* ]]
    [[ $output == *"already desk's disk."* ]]
    [[ $output == *"It holds the config you picked, but that's already copied to RAM."* ]]
}

@test "choose_disk: with two internal disks and neither the machine's, there's no default" {
    config
    usual_disks
    disk "$D/sdb" disk '' 500G 500000000000 '' sata 0 0 '' '' '' ''
    ANSWERS=$'\n2\n' sys 'HOST=desk SOURCE_DISK=""; choose_disk; echo "DISK=$DISK"'
    [ "$status" -eq 0 ]
    [[ $output == *"Enter a number from 1 to 2."* ]]
    [[ $output == *"DISK=$D/sdb"* ]]
    [[ $output == *"$D/sdb has no $D/disk/by-id link; using $D/sdb"* ]]
}

@test "choose_disk: --disk, by path or by name" {
    config
    usual_disks
    sys 'HOST=desk SOURCE_DISK="" DISK_ARG=$1; choose_disk; echo "DISK=$DISK"' "$D/nvme0n1"
    [[ $output == *"DISK=$D/nvme0n1"* ]]
    sys 'HOST=desk SOURCE_DISK="" DISK_ARG=nvme0n1; choose_disk; echo "DISK=$DISK"'
    [[ $output == *"DISK=$D/nvme0n1"* ]]
}

@test "choose_disk: --disk with a disk that's in use, or isn't one, stops" {
    config
    usual_disks
    sys 'HOST=desk SOURCE_DISK="" DISK_ARG=sda; choose_disk'
    [ "$status" -eq 1 ]
    [[ $output == *"--disk sda isn't one of the disks above that can be installed on."* ]]
}

@test "choose_disk: a small disk and a failing one are asked about" {
    config
    disk "$D/sdb" disk '' 32G 32000000000 'Tiny' sata 0 0 '' '' '' ''
    disk "$D/sdc" disk '' 500G 500000000000 'Dying' sata 0 0 '' '' '' ''
    disk "$D/sdd" disk '' 500G 500000000000 'Fine' sata 0 0 '' '' '' ''
    echo 'test result: FAILED!' >"$T/out/smartctl.1"
    echo 'test result: FAILED!' >"$T/out/smartctl.2"
    # The small one, no; the failing one, no; the small one, yes (it
    # fails SMART too: yes again).
    ANSWERS=$'1\n\n2\n\n1\ny\ny\n' sys 'HOST=desk SOURCE_DISK=""; choose_disk; echo "DISK=$DISK HEALTH=$DISK_HEALTH"'
    [ "$status" -eq 0 ]
    [[ $output == *"$D/sdb is only 32G: the system alone takes tens of GB"* ]]
    [[ $output == *"SMART says $D/sdc is failing."* ]]
    [[ $output == *"DISK=$D/sdb HEALTH=FAILED"* ]]
}

@test "choose_disk: every disk in use stops the install, but not a dry run" {
    config
    disk "$D/sda" disk '' 14.9G 16000000000 'Stick' usb 1 1 vfat '' /iso ''
    sys 'HOST=desk SOURCE_DISK=""; choose_disk'
    [ "$status" -eq 1 ]
    [[ $output == *"No disk to install on: every disk is in use."* ]]
    sys 'HOST=desk SOURCE_DISK="" DRY_RUN=1; choose_disk; echo "DISK=[$DISK]"'
    [ "$status" -eq 0 ]
    [[ $output == *"the disk step is skipped in this dry run"* ]]
    [[ $output == *"DISK=[]"* ]]
}

@test "choose_disk: the disk of an install that stopped here can be started over" {
    config
    disk "$D/vda" disk '' 500G 500000000000 'Virtual disk' virtio 0 0 '' '' '' ''
    disk "$D/vda1" part "$D/vda" 512M 536870912 '' '' 0 0 vfat '' "$TARGET/boot" 1111-AAAA
    disk "$D/vda2" part "$D/vda" 499G 499000000000 '' '' 0 0 crypto_LUKS '' "$TARGET" 2222-BBBB
    # Mounted at the install's root by anything else, it's in use like any other.
    sys 'HOST=desk SOURCE_DISK=""; choose_disk'
    [ "$status" -eq 1 ]
    [[ $output == *"in use: $TARGET/boot $TARGET"* ]]
    # What holds it is the install that stopped (--resume's state names
    # its disk): the next one unmounts that and partitions again.
    ANSWERS='' sys 'HOST=desk SOURCE_DISK=""; mkdir -p "$WORK"; printf "DISK=%q\n" "$1" >"$WORK/state"; choose_disk; echo "DISK=$DISK"' "$D/vda"
    [ "$status" -eq 0 ]
    [[ $output == *"DISK=$D/vda"* ]]
    [[ $output != *"in use"* ]]
}

@test "choose_disk: a stopped install's disk that something else uses too stays in use" {
    config
    disk "$D/vda" disk '' 500G 500000000000 'Virtual disk' virtio 0 0 '' '' '' ''
    disk "$D/vda1" part "$D/vda" 499G 499000000000 '' '' 0 0 btrfs '' "$TARGET" 1111-AAAA
    disk "$D/vda2" part "$D/vda" 1G 1000000000 '' '' 0 0 ext4 '' "${TARGET}-other" 2222-BBBB
    sys 'HOST=desk SOURCE_DISK=""; mkdir -p "$WORK"; printf "DISK=%q\n" "$1" >"$WORK/state"; choose_disk' "$D/vda"
    [ "$status" -eq 1 ]
    [[ $output == *"in use: $TARGET ${TARGET}-other"* ]]
}

# --- Read-only mounts -------------------------------------------------------

@test "mount_readonly: read-only, without replaying an ext4 journal" {
    sys 'SCAN_ROOT=$T/scan
         mount_readonly /dev/sdb1 vfat && echo "at=$MOUNTED_AT"
         mount_readonly /dev/sdb2 ext4 && echo "mounts=${#SCAN_MOUNTS[@]}"'
    [ "$output" = "at=$T/scan/sdb1"$'\n'"mounts=2" ]
    [ "$(calls '^mount ')" = "mount -o ro /dev/sdb1 $T/scan/sdb1"$'\n'"mount -o ro,noload /dev/sdb2 $T/scan/sdb2" ]
}

@test "mount_readonly: a partition of the stick the ISO booted from is read through the whole disk" {
    mkdir -p "$ROOTFS/sys/devices/sdb/sdb2"
    echo 2048 >"$ROOTFS/sys/devices/sdb/sdb2/start"
    echo 4096 >"$ROOTFS/sys/devices/sdb/sdb2/size"
    ln -s ../../devices/sdb/sdb2 "$ROOTFS/sys/class/block/sdb2"
    : >"$D/sdb"
    MOUNT_FAIL='^-o ro /' sys 'SCAN_ROOT=$T/scan; mount_readonly /dev/sdb2 vfat && echo "mounts=${#SCAN_MOUNTS[@]}"'
    [ "$output" = "mounts=1" ]
    [ "$(calls '^mount .*loop')" = "mount -o ro,loop,offset=1048576,sizelimit=2097152 $D/sdb $T/scan/sdb2" ]
}

@test "mount_readonly: a filesystem that can't be mounted either way leaves nothing behind" {
    # No such partition in sysfs; one with no size; one that is its own disk.
    mkdir -p "$ROOTFS/sys/devices/sdc/sdc1" "$ROOTFS/sys/devices/sdd/sdd1" "$ROOTFS/sys/devices/x/sde"
    echo 2048 >"$ROOTFS/sys/devices/sdc/sdc1/start"
    echo 2048 >"$ROOTFS/sys/devices/sdd/sdd1/start"
    echo 4096 >"$ROOTFS/sys/devices/sdd/sdd1/size"
    echo 0 >"$ROOTFS/sys/devices/x/sde/start"
    echo 4096 >"$ROOTFS/sys/devices/x/sde/size"
    ln -s ../../devices/sdc/sdc1 "$ROOTFS/sys/class/block/sdc1"
    ln -s ../../devices/sdd/sdd1 "$ROOTFS/sys/class/block/sdd1"
    ln -s ../../devices/x/sde "$ROOTFS/sys/class/block/sde"
    : >"$D/sdd"
    MOUNT_FAIL=. sys 'SCAN_ROOT=$T/scan
        for dev in sdb1 sdc1 sdd1 sde; do mount_readonly /dev/$dev vfat || echo "$dev: no"; done
        echo "mounts=${#SCAN_MOUNTS[@]}"; ls "$T/scan"'
    [ "$output" = $'sdb1: no\nsdc1: no\nsdd1: no\nsde: no\nmounts=0' ]
}

@test "unmount_scans: everything it mounted, lazily where it's busy" {
    UMOUNT_FAIL='^/.*/sdb2$' sys 'SCAN_ROOT=$T/scan
        mount_readonly /dev/sdb1 vfat; mount_readonly /dev/sdb2 vfat
        unmount_scans; echo "mounts=${#SCAN_MOUNTS[@]}"; ls "$T/scan"'
    [ "$output" = "mounts=0" ]
    [ "$(calls '^umount')" = "umount $T/scan/sdb1"$'\n'"umount $T/scan/sdb2"$'\n'"umount -l $T/scan/sdb2" ]
}

# --- Searching the drives -----------------------------------------------------

@test "search_dir: the config repos and the age keys, each named by where it is" {
    repo "$T/stick/succubi-os"
    repo "$T/stick/old/succubi-os"
    mkdir -p "$T/stick/half" && echo '{ }' >"$T/stick/half/flake.nix"
    # A flake with hosts/ that isn't built with SuccubiOS, and the OS itself.
    mkdir -p "$T/stick/other/hosts" && echo '{ outputs = _: { }; }' >"$T/stick/other/flake.nix"
    os_repo "$T/stick/os"
    mkdir -p "$T/stick/personal-secrets"
    cp "$T/age-key.txt" "$T/stick/key.txt"
    sys 'search_dir "$T/stick" "/dev/sdb1 \"STICK\""; search_dir "$T/stick/succubi-os"
         for c in "${CANDIDATES[@]}" "${KEY_FILES[@]}"; do echo "${c//$SEP/ | }"; done | LC_ALL=C sort
         echo "old=${OLD_COPIES[*]} personal=${PERSONAL_DIRS[*]}"'
    # (Sorted: the order they're found in is the filesystem's.)
    [ "${lines[0]}" = "$T/stick/key.txt | /dev/sdb1 \"STICK\" → /key.txt" ]
    [ "${lines[1]}" = "$T/stick/old/succubi-os | /dev/sdb1 \"STICK\" → /old/succubi-os" ]
    [ "${lines[2]}" = "$T/stick/succubi-os | /dev/sdb1 \"STICK\" → /succubi-os" ]
    [ "${#lines[@]}" -eq 4 ]
    [ "${lines[3]}" = "old=/dev/sdb1 \"STICK\" → /os personal=$T/stick/personal-secrets" ]
}

@test "search_dir: a copy or a key thrown away isn't one: Windows' Recycle Bin, a desktop's trash" {
    repo "$T/drive/Users/someone/succubi-os"
    # As Windows shows its Recycle Bin, and as NTFS may have it.
    repo "$T/drive/\$Recycle.Bin/S-1-5-21-1-2-3-1000/\$R69MME3"
    repo "$T/other/\$RECYCLE.BIN/S-1-5-21-1-2-3-1000/\$R6UEE7S"
    repo "$T/drive/RECYCLER/S-1-5-21/Dc1"
    repo "$T/drive/.Trash-1000/files/succubi-os"
    repo "$T/drive/.Trashes/501/succubi-os"
    mkdir -p "$T/drive/System Volume Information" && cp "$T/age-key.txt" "$T/drive/System Volume Information/key.txt"
    cp "$T/age-key.txt" "$T/drive/\$Recycle.Bin/key.txt"
    sys 'search_dir "$T/drive" /dev/sda3; search_dir "$T/other" /dev/sda4
         for c in "${CANDIDATES[@]}" "${KEY_FILES[@]}"; do echo "${c//$SEP/ | }"; done'
    [ "$output" = "$T/drive/Users/someone/succubi-os | /dev/sda3 → /Users/someone/succubi-os" ]
}

@test "scan_devices usb: the sticks' filesystems, mounted read-only; not discs, swap or the ISO's own" {
    repo "$T/devices/sdb1/succubi-os"
    disk /dev/nvme0n1 disk '' 931G 1 '' nvme 0 0 '' '' '' ''
    disk /dev/nvme0n1p1 part /dev/nvme0n1 931G 1 '' '' 0 0 ext4 'root' '' ''
    disk /dev/sdb disk '' 8G 1 '' usb 1 1 '' '' '' ''
    disk /dev/sdb1 part /dev/sdb 8G 1 '' '' '' '' vfat 'MY STICK' '' ''
    disk /dev/sdb2 part /dev/sdb 1G 1 '' '' '' '' swap '' '' ''
    disk /dev/sdb3 part /dev/sdb 1G 1 '' '' '' '' ntfs 'BROKEN' '' ''
    disk /dev/sr0 rom '' 1G 1 '' sata 1 1 iso9660 'nixos-minimal' '' ''
    disk /dev/zram0 disk '' 1G 1 '' '' 0 0 ext4 '' '' ''
    MOUNT_FAIL='sdb3' sys 'SCAN_ROOT=$T/scan; scan_devices usb
        for c in "${CANDIDATES[@]}"; do echo "${c//$SEP/ | }"; done'
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = '    Searching /dev/sdb1 "MY STICK" (vfat)' ]
    [ "${lines[1]}" = '    Skipped /dev/sdb3 "BROKEN": couldn'"'"'t mount its ntfs filesystem.' ]
    [ "${lines[2]}" = "$T/scan/sdb1/succubi-os | /dev/sdb1 \"MY STICK\" → /succubi-os" ]
    [ "${#lines[@]}" -eq 3 ]
}

@test "scan_devices usb: a virtual machine's NIXCFG disc counts, and a stick already mounted is searched where it is" {
    repo "$T/media/stick/succubi-os"
    disk /dev/sr1 rom '' 1G 1 '' sata 1 1 iso9660 'NIXCFG' '' ''
    disk /dev/sdb disk '' 8G 1 '' usb 1 1 vfat 'S' "$T/media/stick" ''
    sys 'SCAN_ROOT=$T/scan; scan_devices usb; echo "found=${#CANDIDATES[@]}"'
    [ "${lines[0]}" = '    Searching /dev/sr1 "NIXCFG" (iso9660)' ]
    [ "${lines[1]}" = "    Searching /dev/sdb \"S\" (mounted at $T/media/stick)" ]
    [ "${lines[2]}" = 'found=1' ]
}

@test "scan_devices other: the internal drives, but not where the running system is mounted" {
    disk /dev/nvme0n1 disk '' 931G 1 '' nvme 0 0 '' '' '' ''
    disk /dev/nvme0n1p1 part /dev/nvme0n1 931G 1 '' '' '' '' ext4 '' / ''
    disk /dev/nvme0n1p2 part /dev/nvme0n1 931G 1 '' '' '' '' ext4 'data' /mnt/data ''
    disk /dev/nvme0n1p3 part /dev/nvme0n1 931G 1 '' '' '' '' btrfs '' '' ''
    disk /dev/sdb disk '' 8G 1 '' usb 1 1 vfat '' '' ''
    sys 'SCAN_ROOT=$T/scan; scan_devices other'
    [ "${lines[0]}" = '    Searching /dev/nvme0n1p2 "data" (mounted at /mnt/data)' ]
    [ "${lines[1]}" = '    Searching /dev/nvme0n1p3 (btrfs)' ]
    [ "${#lines[@]}" -eq 2 ]
}

@test "scan_devices: without root, nothing gets mounted" {
    disk /dev/sdb disk '' 8G 1 '' usb 1 1 vfat '' '' ''
    FAKE_EUID=1000 sys 'SCAN_ROOT=""; scan_devices usb; echo done'
    [ "$output" = done ]
    [ -z "$(calls '^mount')" ]
}

# --- git, and the copies found ------------------------------------------------

@test "run_git: the ISO's git, or one fetched for the occasion" {
    sys 'run_git --version'
    [[ $output == "git version"* ]]
    [ -z "$(calls '^nix')" ]
    HIDE=git sys 'run_git --version'
    [[ $output == "git version"* ]]
    [ "$(calls '^nix')" = 'nix run nixpkgs#git -- --version' ]
}

@test "clone_repo: a git URL is cloned and searched" {
    origin
    sys 'clone_repo https://example.org/succubi-os.git; echo "${CANDIDATES[0]//$SEP/ | }"'
    [ "$status" -eq 0 ]
    [ "${lines[-1]}" = "$WORK/clone | https://example.org/succubi-os.git → /" ]
}

@test "clone_repo: a URL that can't be cloned stops the install" {
    sys 'clone_repo "file://$T/nowhere" 2>&1'
    [ "$status" -eq 1 ]
    [[ $output == *"Couldn't clone file://$T/nowhere."* ]]
}

@test "repo_timestamp: the last commit's time, or the newest .nix file's" {
    repo "$T/a"
    git -C "$T/a" init --quiet
    GIT_COMMITTER_DATE='2024-01-02T03:04:05Z' commit "$T/a" first flake.nix
    repo "$T/b"
    find "$T/b" -type f -exec touch -d '2020-01-01T00:00:00Z' {} +
    touch -d '2023-05-06T07:08:09Z' "$T/b/variables.nix"
    mkdir "$T/c"
    sys 'repo_timestamp "$T/a"; repo_timestamp "$T/b"; repo_timestamp "$T/c"'
    [ "$output" = "$(date -d 2024-01-02T03:04:05Z +%s)"$'\n'"$(date -d 2023-05-06T07:08:09Z +%s)"$'\n0' ]
}

@test "repo_timestamp: a .git it can't read falls back to the files" {
    repo "$T/b"
    find "$T/b" -type f -exec touch -d '2023-05-06T07:08:09Z' {} +
    mkdir "$T/b/.git"
    sys 'repo_timestamp "$T/b"'
    [ "$output" = "$(date -d 2023-05-06T07:08:09Z +%s)" ]
}

@test "describe_repo: its machines, and its last commit or change" {
    repo "$T/a"
    git -C "$T/a" init --quiet
    git -C "$T/a" add -A
    git -C "$T/a" commit --quiet -m 'the first one'
    sys 'describe_repo "$T/a"'
    [[ $output == "machines: desk, lap; commit "*": the first one" ]]
    echo '# changed' >>"$T/a/flake.nix"
    sys 'describe_repo "$T/a"'
    [[ $output == *": the first one, plus uncommitted changes" ]]
}

@test "describe_repo: without git history, when it last changed" {
    repo "$T/b"
    find "$T/b" -type f -exec touch -d '2023-05-06 07:08:09' {} +
    rm -r "$T/b/hosts"
    sys 'describe_repo "$T/b"'
    [ "$output" = 'machines: none; no git history, last changed 2023-05-06 07:08' ]
}

# --- find_repo ------------------------------------------------------------------

@test "find_repo: a folder given as SOURCE, and the disk it's on" {
    repo "$T/stick/succubi-os"
    echo "$T/stick|/dev/mapper/crypt[/sub]|btrfs|rw|rw" >"$T/mounts"
    disk /dev/sdb disk '' 8G 1 '' usb 1 1 '' '' '' ''
    disk /dev/sdb1 part /dev/sdb 8G 1 '' '' '' '' crypto_LUKS '' '' ''
    disk /dev/mapper/crypt crypt /dev/sdb1 8G 1 '' '' '' '' btrfs '' '' ''
    sys 'SOURCE_ARG=$T/stick; find_repo; echo "DIR=$SOURCE_DIR DESC=$SOURCE_DESC DISK=$SOURCE_DISK"'
    [ "$status" -eq 0 ]
    [[ $output == *" 1) $T/stick/succubi-os"* ]]
    [[ $output == *"machines: desk, lap; no git history"* ]]
    [ "${lines[-1]}" = "DIR=$T/stick/succubi-os DESC=$T/stick/succubi-os DISK=/dev/sdb" ]
}

@test "find_repo: a SOURCE that isn't a folder, or has no copy in it, stops" {
    sys 'SOURCE_ARG=$T/nowhere; find_repo'
    [ "$status" -eq 1 ]
    [[ $output == *"$T/nowhere isn't a directory."* ]]
    mkdir "$T/empty"
    sys 'SOURCE_ARG=$T/empty; find_repo'
    [ "$status" -eq 1 ]
    [[ $output == *"No config repo in $T/empty"* ]]
}

@test "find_repo: no config repo on any drive: a new one, for a new machine" {
    disk /dev/sdb disk '' 8G 1 '' usb 1 1 vfat 'EMPTY' '' ''
    sys 'SCAN_ROOT=$T/scan; find_repo; echo "NEW=$NEW_CONFIG DIR=[$SOURCE_DIR] DESC=[$SOURCE_DESC] DISK=[$SOURCE_DISK]"'
    [ "$status" -eq 0 ]
    [[ $output == *"None on USB sticks; trying the other drives."* ]]
    [[ $output == *"No config repo on the drives: starting a new one, for a new machine."* ]]
    [ "${lines[-1]}" = 'NEW=1 DIR=[] DESC=[a new config] DISK=[]' ]
}

@test "find_repo: the OS with machines inside it, as it used to be installed from, is said and not used" {
    os_repo "$T/devices/sdb1/succubi-os"
    mkdir -p "$T/devices/sdb1/succubi-os/hosts/old-machine"
    disk /dev/sdb disk '' 8G 1 '' usb 1 1 '' '' '' ''
    disk /dev/sdb1 part /dev/sdb 8G 1 '' '' '' '' vfat NIXCFG '' ''
    sys 'SCAN_ROOT=$T/scan; find_repo; echo "NEW=$NEW_CONFIG"'
    [ "$status" -eq 0 ]
    [[ $output == *'Not used: /dev/sdb1 "NIXCFG" → /succubi-os is SuccubiOS as it was when machines lived inside it.'* ]]
    [[ $output == *"docs/migrating.md"* ]]
    [ "${lines[-1]}" = 'NEW=1' ]
}

@test "find_repo: a git URL as SOURCE is cloned" {
    origin
    sys 'SOURCE_ARG=https://example.org/succubi-os.git; find_repo; echo "DIR=$SOURCE_DIR DISK=[$SOURCE_DISK]"'
    [ "$status" -eq 0 ]
    [ "${lines[-1]}" = "DIR=$WORK/clone DISK=[]" ]
}

@test "find_repo: no SOURCE: the sticks first, then the other drives" {
    repo "$T/devices/nvme0n1p1/home/me/succubi-os"
    disk /dev/nvme0n1 disk '' 931G 1 '' nvme 0 0 '' '' '' ''
    disk /dev/nvme0n1p1 part /dev/nvme0n1 931G 1 '' '' '' '' ext4 '' '' ''
    disk /dev/sdb disk '' 8G 1 '' usb 1 1 vfat 'EMPTY' '' ''
    sys 'SCAN_ROOT=$T/scan; find_repo; echo "DESC=$SOURCE_DESC"'
    [ "$status" -eq 0 ]
    [[ $output == *"None on USB sticks; trying the other drives."* ]]
    [ "${lines[-1]}" = 'DESC=/dev/nvme0n1p1 → /home/me/succubi-os' ]
}

@test "find_repo: with several copies it asks which, suggesting the newest" {
    repo "$T/stick/old"
    repo "$T/stick/new"
    find "$T/stick/old" -type f -exec touch -d '2020-01-01' {} +
    find "$T/stick/new" -type f -exec touch -d '2024-01-01' {} +
    ANSWERS='' sys 'SOURCE_ARG=$T/stick; find_repo; echo "DIR=$SOURCE_DIR"'
    [[ $output == *"Found 2 of them:"* ]]
    [ "${lines[-1]}" = "DIR=$T/stick/new" ]
    # The older one, by the number it was listed under (the order is the
    # filesystem's).
    old=$(sed -n "s|^ *\([0-9]\)) $T/stick/old\$|\1|p" <<<"$output")
    ANSWERS=$old sys 'SOURCE_ARG=$T/stick; find_repo; echo "DIR=$SOURCE_DIR"'
    [ "${lines[-1]}" = "DIR=$T/stick/old" ]
}

# --- The copy it installs from ----------------------------------------------------

@test "copy_source: the whole copy for ~/.succubi-os, and one without .git to build" {
    repo "$T/stick/succubi-os"
    git -C "$T/stick/succubi-os" init --quiet
    git -C "$T/stick/succubi-os" add -A
    git -C "$T/stick/succubi-os" commit --quiet -m first
    ln -s /nix/store/x "$T/stick/succubi-os/result"
    ln -s /nix/store/y "$T/stick/succubi-os/result-man"
    cp "$T/age-key.txt" "$T/stick/succubi-os/key.txt"
    sys 'SOURCE_DIR=$T/stick/succubi-os SOURCE_DESC="the stick"; copy_source'
    [ "$status" -eq 0 ]
    [[ $output == *"Left key.txt out of the copy"* ]]
    [ "${lines[-1]}" = "    Using the stick, copied to $WORK." ]
    [ -d "$WORK/repo/.git" ] && [ ! -e "$WORK/config/.git" ]
    [ ! -e "$WORK/repo/result" ] && [ ! -e "$WORK/repo/result-man" ] && [ ! -e "$WORK/config/key.txt" ]
    [ -f "$WORK/config/hosts/desk/variables.nix" ]
    # Built with the lock that pins the OS being installed; the config's
    # own lock stays in the copy that's kept.
    grep -q '"succubi-os"' "$WORK/config/flake.lock"
    [ "$(cat "$WORK/repo/flake.lock")" = '{ "own": true }' ]
}

@test "copy_source: a new config is the OS's template, with no machines yet" {
    chmod -R a-w "$OS_DIR/templates"
    sys 'NEW_CONFIG=1 SOURCE_DESC="a new config"; copy_source; echo "PINNED=$LOCK_PINNED"'
    chmod -R u+w "$OS_DIR/templates"
    [ "$status" -eq 0 ]
    [[ $output == *"A new config, in $WORK."* ]]
    [ "${lines[-1]}" = PINNED=1 ]
    cmp "$OS_DIR/templates/config/flake.nix" "$WORK/repo/flake.nix"
    [ -f "$WORK/repo/.gitignore" ] && [ ! -e "$WORK/repo/.git" ] && [ ! -e "$WORK/repo/flake.lock" ]
    [ -d "$WORK/config/hosts" ] && [ -z "$(ls "$WORK/config/hosts")" ]
    # Out of a store nothing can be written in, into a copy that can.
    [ "$(stat -c %a "$WORK/config/flake.nix")" = 644 ] && [ "$(stat -c %a "$WORK/config/hosts")" = 755 ]
    grep -q '"succubi-os"' "$WORK/config/flake.lock"
}

@test "build_lock: the ISO's ready-made lock when the OS is the ISO's, else the OS works it out" {
    config
    echo '{ "from": "the stick" }' >"$T/stick.lock"
    sys 'STICK_REPO=$OS_DIR STICK_LOCK=$T/stick.lock; build_lock; echo "PINNED=$LOCK_PINNED"'
    [ "$status" -eq 0 ]
    [ "$output" = PINNED=1 ]
    [ "$(cat "$WORK/config/flake.lock")" = '{ "from": "the stick" }' ]
    [ -z "$(calls nix-lock)" ]
    # A lock lying around for another copy of the OS isn't this one's.
    sys 'STICK_REPO=$T/elsewhere STICK_LOCK=$T/stick.lock; build_lock'
    [ "$status" -eq 0 ]
    [ "$(calls '^nix eval --raw')" = "nix eval --raw path:$OS_DIR#lib.configLock" ]
    grep -q '"rev"' "$WORK/config/flake.lock"
}

@test "build_lock: an OS with changes nobody committed gives a lock for this machine only" {
    config
    echo '{"nodes":{"succubi-os":{"locked":{"type":"path","path":"/nix/store/x-source"}}}}' >"$T/out/nix-lock"
    sys 'build_lock; echo "PINNED=$LOCK_PINNED"'
    [ "$status" -eq 0 ]
    [ "$output" = PINNED=0 ]
    # As jq writes the ISO's.
    printf '{\n  "locked": {\n    "type": "path"\n  }\n}\n' >"$T/stick.lock"
    sys 'STICK_REPO=$OS_DIR STICK_LOCK=$T/stick.lock; build_lock; echo "PINNED=$LOCK_PINNED"'
    [ "$output" = PINNED=0 ]
}

@test "build_lock: an OS that can't say its lock stops the install" {
    config
    fails nix-lock 1
    sys 'build_lock'
    [ "$status" -eq 1 ]
    [[ $output == *"Couldn't work out the flake.lock that builds a machine with the SuccubiOS in $OS_DIR"* ]]
}

@test "fix_modes: on an ISO without git, it's fetched to ask for the modes" {
    d=$T/copy
    repo "$d"
    git -C "$d" init --quiet
    git -C "$d" add -A
    git -C "$d" update-index --chmod=+x tool.sh
    git -C "$d" commit --quiet -m first
    chmod -R 777 "$d"
    HIDE=git sys 'fix_modes "$T/copy"'
    [ "$status" -eq 0 ]
    [[ $output == *"No git on this ISO: fetching it to restore the file modes git recorded"* ]]
    [ "$(stat -c %a "$d/tool.sh")" = 755 ]
    [ "$(stat -c %a "$d/flake.nix")" = 644 ]
}
