#!/usr/bin/env bats
# fresh-install.sh from its first checks to the reboot: the preflight,
# the wait for a system built elsewhere, the evaluation, the wipe, disko,
# nixos-install with its retries and the boot partition it may have to
# make again, and everything it puts in place after.

load helpers
load system

setup() {
    common_setup
    fake_machine
    config
    LOGS=$TARGET/var/log/fresh-install
}

ram() { printf 'MemTotal:       %s kB\nMemAvailable:   %s kB\n' "$1" "$1" >"$ROOTFS/proc/meminfo"; }

# The new system's disk as disko leaves it: mounted at $TARGET, with a
# FAT boot partition.
partitioned() {
    mkdir -p "$TARGET/boot" "$TARGET/etc"
    echo "$TARGET|/dev/mapper/root|btrfs|rw|rw" >>"$T/mounts"
    echo "$TARGET/boot|/dev/vda1|vfat|rw,relatime,fmask=0077|${1-rw}" >>"$T/mounts"
    disk /dev/vda disk '' 500G 500000000000 '' virtio 0 0 '' '' '' ''
    disk /dev/vda1 part /dev/vda 512M 536870912 '' '' '' '' vfat '' "$TARGET/boot" 1111-AAAA
    disk /dev/vda2 part /dev/vda 499G 499000000000 '' '' '' '' crypto_LUKS '' '' ''
    disk /dev/mapper/root crypt /dev/vda2 499G 499000000000 '' '' '' '' btrfs '' "$TARGET" ''
}

# A system another machine built, already in the new disk's store.
system_built_elsewhere() {
    mkdir -p "$TARGET/nix/store/abc-system"
    : >"$TARGET/nix/store/abc-system/nixos-version"
    echo /nix/store/abc-system >"$WORK/system"
}

install_args() { calls '^nixos-install' | sed 's/^nixos-install //'; }

# --- setup ----------------------------------------------------------------

@test "setup: as root, the work files go to RAM and the drives get searched" {
    FAKE_TTY=1 sys 'setup; echo "WORK=$WORK SCAN=$SCAN_ROOT CONFIG=$CONFIG_DIR COPY=$SRC_COPY"'
    [ "$output" = "WORK=$ROOTFS/root/fresh-install SCAN=$ROOTFS/run/fresh-install CONFIG=$ROOTFS/root/fresh-install/config COPY=$ROOTFS/root/fresh-install/repo" ]
    [ -d "$ROOTFS/root/fresh-install" ]
}

@test "setup: a dry run works without root, in a folder of its own" {
    FAKE_EUID=1000 TMPDIR=$T sys 'DRY_RUN=1; setup; echo "WORK=$WORK SCAN=[$SCAN_ROOT]"'
    [[ $output == *"Not root: only drives that are already mounted get searched, and SMART isn't checked."* ]]
    [[ ${lines[-1]} == "WORK=$T/fresh-install."*" SCAN=[]" ]]
}

@test "setup: a real run needs root, and a terminal to ask on" {
    FAKE_EUID=1000 sys setup
    [ "$status" -eq 1 ]
    [[ $output == *"Run it as root: sudo bash fresh-install.sh (or try it out with --dry-run)."* ]]
    sys setup
    [ "$status" -eq 1 ]
    [[ $output == *"Run it from a terminal: it has questions to ask."* ]]
}

# --- Memory -----------------------------------------------------------------

@test "check_memory: with 8 GB or more, nothing to do" {
    sys check_memory
    [ "$output" = '    RAM: 32 GB, 12000 MiB free.' ]
    [ -z "$(calls 'zram|swap')" ]
}

@test "check_memory: below 8 GB, compressed swap in RAM" {
    ram 6291456
    echo /dev/zram0 >"$T/out/zramctl"
    sys check_memory
    [ "$status" -eq 0 ]
    [[ $output == *"Added 6144 MiB of compressed swap in RAM (/dev/zram0)"* ]]
    [[ $output != *"Under 4 GB"* ]]
    [ "$(calls 'zram|swap')" = $'modprobe zram\nzramctl --find --size 6144M --algorithm zstd\nmkswap /dev/zram0\nswapon --priority 100 /dev/zram0' ]
}

@test "check_memory: below 4 GB it says the install may still be slow, also when the swap can't be added" {
    ram 3900000
    fails modprobe 1
    sys check_memory
    [ "$status" -eq 0 ]
    [[ $output == *"Couldn't add swap, and with 3 GB of RAM the evaluation and install may crawl."* ]]
    [[ $output == *"Under 4 GB of RAM: installing this configuration from the live ISO may still be very slow."* ]]
}

@test "check_memory: not with swap already there, in a dry run, or without root" {
    ram 3900000
    sys 'DRY_RUN=1; check_memory'
    FAKE_EUID=1000 sys check_memory
    printf '/dev/zram0 partition 1000 0 100\n' >>"$ROOTFS/proc/swaps"
    sys check_memory
    [ -z "$(calls 'zram|swap')" ]
}

# --- A system built on another machine ------------------------------------------

@test "choose_builder: below 6 GB it offers to have another machine build the system" {
    ram 4000000
    ANSWERS='' sys 'choose_builder; echo "ELSEWHERE=$ELSEWHERE"'
    [[ $output == *"This machine has 3 GB of RAM: building its system here can take many hours, or freeze it."* ]]
    [ "${lines[-1]}" = 'ELSEWHERE=1' ]
    ANSWERS='n' sys 'choose_builder; echo "ELSEWHERE=$ELSEWHERE"'
    [ "${lines[-1]}" = 'ELSEWHERE=0' ]
}

@test "choose_builder: not asked with enough RAM, in a dry run, or when --build-elsewhere said so" {
    sys 'choose_builder; echo "ELSEWHERE=$ELSEWHERE"'
    [ "$output" = 'ELSEWHERE=0' ]
    ram 4000000
    sys 'DRY_RUN=1; choose_builder; ELSEWHERE=1 DRY_RUN=0; choose_builder; echo "ELSEWHERE=$ELSEWHERE"'
    [ "$output" = 'ELSEWHERE=1' ]
}

@test "own_address: this machine's address on the network" {
    echo '2: eth0    inet 192.168.1.7/24 brd 192.168.1.255 scope global dynamic eth0' >"$T/out/ip"
    sys own_address
    [ "$output" = 192.168.1.7 ]
}

@test "wait_for_system: a system that's already there (a resumed install)" {
    system_built_elsewhere
    sys 'wait_for_system; echo "SYSTEM=$SYSTEM"'
    [ "$output" = 'SYSTEM=/nix/store/abc-system' ]
}

@test "wait_for_system: says what to run on the other machine, and waits for it" {
    echo '2: eth0    inet 192.168.1.7/24 brd 192.168.1.255 scope global dynamic eth0' >"$T/out/ip"
    mkdir -p "$TARGET/nix/store/abc-system"
    : >"$TARGET/nix/store/abc-system/nixos-version"
    echo 'if ((call >= 2)); then echo /nix/store/abc-system >"$WORK/system"; fi' >"$T/hook/sleep"
    FAKE_TTY=1 sys 'wait_for_system; echo "SYSTEM=$SYSTEM"'
    [ "$status" -eq 0 ]
    [[ $output == *"nix run github:hellenast/succubi-os#build-for -- 192.168.1.7"* ]]
    [[ $output == *"waiting for the system 2s"* ]]
    [[ $output == *"The system arrived: /nix/store/abc-system"* ]]
    [ "${lines[-1]}" = 'SYSTEM=/nix/store/abc-system' ]
}

@test "wait_for_system: a path that isn't a system in the new store doesn't count" {
    echo /somewhere/else >"$WORK/system"
    echo 'if ((call >= 1)); then mkdir -p "$TARGET/nix/store/abc-system"; : >"$TARGET/nix/store/abc-system/nixos-version"; echo /nix/store/abc-system >"$WORK/system"; fi' >"$T/hook/sleep"
    sys 'wait_for_system; echo "SYSTEM=$SYSTEM"'
    [[ $output == *"nix run github:hellenast/succubi-os#build-for -- THIS-ADDRESS"* ]]
    [ "${lines[-1]}" = 'SYSTEM=/nix/store/abc-system' ]
}

# --- UEFI and the network ---------------------------------------------------------

@test "check_uefi: an ISO booted in legacy BIOS mode can't install this" {
    sys 'check_uefi; echo fine'
    [ "$output" = fine ]
    rmdir "$ROOTFS/sys/firmware/efi"
    sys check_uefi
    [ "$status" -eq 1 ]
    [[ $output == *"The ISO was booted in legacy BIOS mode"* ]]
}

@test "check_network: online" {
    sys check_network
    [ "$status" -eq 0 ]
    [[ $output == *"Online."* ]]
    [ "$(calls '^curl')" = 'curl -sf --max-time 10 -o /dev/null https://cache.nixos.org/nix-cache-info' ]
}

@test "check_network: offline: joins a Wi-Fi network through nmcli" {
    fails curl 1
    ANSWERS=$'\nhome wifi\n' sys check_network
    [ "$status" -eq 0 ]
    [[ $output == *"Can't reach cache.nixos.org"* ]]
    [[ $output == *"Online."* ]]
    [ "$(calls '^nmcli' | tail -n 1)" = 'nmcli --ask device wifi connect home wifi' ]
}

@test "check_network: Wi-Fi declined: checks again when asked to" {
    fails curl 1
    ANSWERS=$'n\n\n' sys check_network
    [ "$status" -eq 0 ]
    [ -z "$(calls '^nmcli')" ]
    [ "$(calls '^curl' | wc -l)" -eq 2 ]
}

@test "check_network: no nmcli: says how to get online, and stops when that's given up on" {
    fails curl 1 1
    ANSWERS=$'\nn\n' HIDE=nmcli sys check_network
    [ "$status" -eq 1 ]
    [[ $output == *"Plug in Ethernet, or set up Wi-Fi from another console"* ]]
    [[ $output == *"Aborted: no network."* ]]
}

@test "connect_wifi: no name typed leaves it; a network that can't be joined is said" {
    ANSWERS='' sys connect_wifi
    [ "$status" -eq 0 ]
    [ "$(calls '^nmcli' | wc -l)" -eq 2 ]
    fails nmcli 0 0 1
    ANSWERS='cafe' sys connect_wifi
    [ "$status" -eq 0 ]
    [[ $output == *"Couldn't connect to cafe."* ]]
}

# --- The evaluation, the summary, the confirmation ---------------------------------

@test "evaluate: the whole configuration, before anything is written" {
    sys 'HOST=desk; evaluate'
    [ "$status" -eq 0 ]
    [[ $output == *"Nothing is written to any disk yet."* ]]
    [[ $output =~ "It evaluates ("[01]"s)." ]]
    [ "$(calls 'nixosConfigurations')" = "nix eval --no-eval-cache --raw $WORK/config#nixosConfigurations.\"desk\".config.system.build.toplevel.drvPath" ]
}

@test "evaluate: one that doesn't evaluate shows the end of the error, without the warnings" {
    printf 'warning: Git tree is dirty\nerror: attribute missing\n       at modules/x.nix:3\n' >"$T/out/nix-toplevel.failed"
    fails nix-toplevel 1
    sys 'HOST=desk; evaluate || echo "rc=$?"'
    [[ $output == *"It doesn't evaluate. The end of the error (all of it: $WORK/eval.log):"* ]]
    [[ $output == *"    error: attribute missing"* ]]
    [[ $output != *"Git tree is dirty"* ]]
    [ "${lines[-1]}" = 'rc=1' ]
}

summary='HOST=desk USERNAME=tester SOURCE_DESC="the stick"; load_modules; init_selection'

@test "show_summary: everything that was decided" {
    sys "AGE_KEY=x AGE_KEY_FROM='the stick → /key.txt' RECIPIENTS=age1x; $summary
         DISK=/dev/vda DISK_DESC='500G disk, virtio' DISK_HEALTH=passed DISK_ID=/dev/disk/by-id/virtio-1
         PERSONAL_FOUND=env HW_STATUS='matches this machine' SSH_STATUS='off: no SSH server' NOTES=('a note'); show_summary"
    [ "$status" -eq 0 ]
    [[ $output == *"SSH       off: no SSH server"* ]]
    [[ $output == *"Config    the stick"* ]]
    [[ $output == *"Machine   desk: desktop, amd CPU, GPUs: amd, keyboard: us intl"* ]]
    [[ $output == *"User      tester"* ]]
    [[ $output == *"Disk      /dev/vda (500G disk, virtio, SMART passed)"* ]]
    [[ $output == *"          → /dev/disk/by-id/virtio-1"* ]]
    [[ $output == *"Age key   the stick → /key.txt"* ]]
    [[ $output == *"Tokens    env, from the stick, for \`secrets init\`"* ]]
    [[ $output == *"Hardware  matches this machine"* ]]
    [[ $output == *"Modules   none left out"* ]]
    [[ $output == *"!!  a note"* ]]
}

@test "show_summary: no key, and a dry run with no disk" {
    sys "RECIPIENTS=age1x; $summary; show_summary"
    [[ $output == *"Disk      none (dry run)"* ]]
    [[ $output == *"Age key   none: system/secrets and what needs it are left out"* ]]
    [[ $output == *"Modules   left out: system/secrets, network/protonvpn"* ]]
    [[ $output != *"Tokens"* ]]
    sys "AGE_KEY=x; $summary; show_summary"
    [[ $output == *"Age key   not needed"* ]]
}

@test "confirm_wipe: only YES goes on" {
    partitioned
    ANSWERS='YES' sys 'DISK=/dev/vda DISK_DESC="500G disk"; confirm_wipe; echo confirmed'
    [[ $output == *"EVERYTHING ON /dev/vda (500G disk) WILL BE ERASED:"* ]]
    [[ $output == *"    /dev/vda1 512M vfat"* ]]
    [ "${lines[-1]}" = confirmed ]
    ANSWERS='yes' sys 'DISK=/dev/vda DISK_DESC="500G disk"; confirm_wipe; echo confirmed'
    [ "$status" -eq 1 ]
    [[ $output == *"Aborted; nothing was written."* ]]
}

# --- Before and during disko -------------------------------------------------------

@test "free_install_root: whatever is mounted where the new system goes, and its swap" {
    printf '%s file 100 0 -2\n/dev/zram0 partition 100 0 100\n' "$TARGET/swap/swapfile" >>"$ROOTFS/proc/swaps"
    printf '%s\n' "/|/dev/root|ext4|rw|rw" "$TARGET|/dev/sdb1|vfat|rw|rw" "$TARGET/sub dir|/dev/sdb2|vfat|rw|rw" "${TARGET}2|/dev/sdc|vfat|rw|rw" >"$T/mounts"
    UMOUNT_FAIL='^/.*sub dir$' sys free_install_root
    [ "$status" -eq 0 ]
    [ "$(calls '^swapoff')" = "swapoff $TARGET/swap/swapfile" ]
    [ "$(calls '^umount')" = "umount $TARGET/sub dir"$'\n'"umount -l $TARGET/sub dir"$'\n'"umount $TARGET" ]
    [ "$(cat "$T/mounts")" = "/|/dev/root|ext4|rw|rw"$'\n'"${TARGET}2|/dev/sdc|vfat|rw|rw" ]
}

@test "free_install_root: something that can't be unmounted stops the install" {
    echo "$TARGET|/dev/sdb1|vfat|rw|rw" >"$T/mounts"
    UMOUNT_FAIL=. sys free_install_root
    [ "$status" -eq 1 ]
    [[ $output == *"Couldn't unmount $TARGET."* ]]
}

@test "run_disko: the OS's own disko, wiping and mounting at the target" {
    sys 'HOST=desk DISK=/dev/vda; run_disko'
    [ "$status" -eq 0 ]
    [ "$(calls '^nix run')" = "nix run path:$OS_DIR#disko -- --mode destroy,format,mount --yes-wipe-all-disks --root-mountpoint $TARGET --flake $WORK/config#desk" ]
}

@test "run_disko: a failure can be run again, or stopped at" {
    printf 'Filesystem 1M-blocks Used Available\ntmpfs 4000 1000 3000\n' >"$T/out/df"
    fails nix-disko 1
    ANSWERS='' sys 'HOST=desk DISK=/dev/vda; run_disko'
    [ "$status" -eq 0 ]
    [[ $output == *"disko failed. (A mistyped passphrase confirmation stops it too.)"* ]]
    [ "$(calls '^nix run' | wc -l)" -eq 2 ]
    fails nix-disko 1
    ANSWERS='n' sys 'HOST=desk DISK=/dev/vda; run_disko'
    [ "$status" -eq 1 ]
    [[ $output == *"Stopped after disko failed; /dev/vda may be partly wiped."* ]]
}

@test "run_disko: a live ISO whose store ran out of room says so, instead of asking" {
    printf 'Filesystem 1M-blocks Used Available\ntmpfs 4000 3900 100\n' >"$T/out/df"
    fails nix-disko 1
    sys 'HOST=desk DISK=/dev/vda; run_disko'
    [ "$status" -eq 1 ]
    [[ $output == *"disko failed: the live ISO's Nix store is out of space (100 MiB left; it lives in RAM)."* ]]
}

# --- What nixos-install printed ------------------------------------------------------

@test "run_logged: what the command prints is on screen and in the file" {
    # The real script, which gives the command a terminal of its own.
    rm "$STUBS/script"
    sys 'run_logged "$T/run.log" bash -c "echo \"two  words\"; exit 3" </dev/null || echo "rc=$?"'
    [[ $output == *"two  words"* ]]
    [[ ${lines[-1]} == "rc=3" ]]
    grep -q 'two  words' "$T/run.log"
}

@test "run_logged: without script, the command just runs" {
    HIDE=script sys 'run_logged "$T/run.log" echo hello; echo "rc=$?"'
    [ "$output" = $'hello\nrc=0' ]
    [ ! -e "$T/run.log" ]
}

@test "tidy_log: plain text, without colours or Nix's status line" {
    printf 'Script started on today\n\e[1mbuilding\e[0m foo\r\n[1/2/30 built, 4 copied (1.0/2.0 MiB), 0.5 MiB DL] building foo\r[2/2/30 built] more\rerror: it broke\r\n\n   \nScript done on today\n' >"$T/raw"
    sys 'tidy_log "$T/raw"'
    [ "$output" = $'building foo\nerror: it broke' ]
}

@test "kernel_errors: what the kernel logged as an error since a moment" {
    echo 'Out of memory: Killed process 123 (cc1plus)' >"$T/out/journalctl"
    sys 'kernel_errors 1700000000'
    [ "$output" = 'Out of memory: Killed process 123 (cc1plus)' ]
    [ "$(calls '^journalctl')" = 'journalctl -k -q --no-pager -o cat -p err --since @1700000000' ]
    fails journalctl 1
    sys 'kernel_errors 1700000000; echo "rc=$?"'
    [ "$output" = 'rc=0' ]
}

# --- The boot partition ----------------------------------------------------------------

@test "remember_boot_partition: the FAT partition at /boot, and how it's mounted" {
    partitioned
    sys 'remember_boot_partition; echo "DEV=$BOOT_DEV OPTS=$BOOT_OPTS"'
    [ "$output" = 'DEV=/dev/vda1 OPTS=rw,relatime,fmask=0077' ]
}

@test "remember_boot_partition: a layout without one turns the checks off" {
    echo "$TARGET|/dev/mapper/root|btrfs|rw|rw" >"$T/mounts"
    sys 'remember_boot_partition; echo "DEV=[$BOOT_DEV] OPTS=[$BOOT_OPTS]"
         boot_partition_damaged || echo "not damaged"'
    [ "$output" = $'DEV=[] OPTS=[]\nnot damaged' ]
}

@test "mount_boot_partition: says what to do by hand when it can't" {
    MOUNT_FAIL=. sys 'BOOT_DEV=/dev/vda1 BOOT_OPTS=rw; mount_boot_partition'
    [ "$status" -eq 1 ]
    [[ $output == *"Couldn't mount the boot partition again. By hand: mount /dev/vda1 $TARGET/boot — then: sudo fresh-install --resume"* ]]
}

@test "boot_partition_damaged: read-only means the kernel found damage" {
    partitioned ro
    sys 'remember_boot_partition; boot_partition_damaged && echo "$BOOT_DAMAGE"'
    [ "$output" = 'the kernel found it damaged and made it read-only' ]
    [ -z "$(calls '^fsck')" ]
}

@test "boot_partition_damaged: a sound one, checked lightly and with fsck" {
    partitioned
    sys 'remember_boot_partition; boot_partition_damaged || echo light=sound; boot_partition_damaged deep || echo deep=sound'
    [ "$output" = $'light=sound\ndeep=sound' ]
    [ "$(calls '^(sync|umount|fsck.vfat|mount) ')" = "sync "$'\n'"umount $TARGET/boot"$'\n'"fsck.vfat -n /dev/vda1"$'\n'"mount -t vfat -o rw,relatime,fmask=0077 /dev/vda1 $TARGET/boot" ]
}

@test "boot_partition_damaged deep: errors fsck finds are damage, and kept in the logs" {
    partitioned
    mkdir -p "$LOGS"
    echo 'FATs differ' >"$T/out/fsck.vfat.failed"
    fails fsck.vfat 1
    sys 'remember_boot_partition; boot_partition_damaged deep && echo "$BOOT_DAMAGE"'
    [ "$output" = 'fsck found errors in it' ]
    [ "$(cat "$LOGS/boot-partition-fsck.log")" = 'FATs differ' ]
}

@test "boot_partition_damaged deep: not damage when it couldn't be checked" {
    partitioned
    fails fsck.vfat 8
    sys 'remember_boot_partition; boot_partition_damaged deep || echo sound'
    [ "$output" = sound ]
    HIDE=fsck.vfat sys 'remember_boot_partition; boot_partition_damaged deep || echo sound'
    [ "$output" = sound ]
    UMOUNT_FAIL=. sys 'remember_boot_partition; boot_partition_damaged deep || echo sound'
    [ "$output" = sound ]
}

@test "rebuild_boot_partition: a new filesystem, mounted as it was" {
    partitioned ro
    mkdir -p "$LOGS"
    sys 'remember_boot_partition; BOOT_DAMAGE="it broke"; rebuild_boot_partition'
    [ "$status" -eq 0 ]
    [ "$(calls '^(umount|mkfs.vfat|mount) ')" = "umount $TARGET/boot"$'\n'"mkfs.vfat -F 32 /dev/vda1"$'\n'"mount -t vfat -o rw,relatime,fmask=0077 /dev/vda1 $TARGET/boot" ]
    [[ $(cat "$LOGS/boot-partition-rebuilt") == *": it broke; made again" ]]
}

@test "rebuild_boot_partition: stops, saying what to do by hand, when it can't" {
    partitioned
    UMOUNT_FAIL=. sys 'remember_boot_partition; rebuild_boot_partition'
    [ "$status" -eq 1 ]
    [[ $output == *"Couldn't unmount the damaged boot partition. By hand: umount $TARGET/boot; mkfs.vfat -F 32 /dev/vda1"* ]]
    fails mkfs.vfat 1
    sys 'remember_boot_partition; umount "$TARGET/boot"; rebuild_boot_partition'
    [ "$status" -eq 1 ]
    [[ $output == *"Couldn't make the boot partition's filesystem again."* ]]
}

# --- install_nixos ------------------------------------------------------------------------

@test "install_nixos: installs the flake, keeps what it printed, checks the boot partition" {
    partitioned
    echo 'copying path foo' >"$T/out/nixos-install"
    sys 'HOST=desk FULL=1; install_nixos'
    [ "$status" -eq 0 ]
    [[ $output == *"It downloads several GiB and builds a few packages from source"* ]]
    [ "$(install_args)" = "--flake $WORK/config#desk --root $TARGET --no-root-passwd --no-channel-copy --max-jobs auto --cores 0" ]
    [ "$(cat "$LOGS/nixos-install-1.log")" = 'copying path foo' ]
    [ ! -e "$LOGS/nixos-install-1.log.raw" ] && [ ! -e "$TARGET/var/tmp/fresh-install" ]
    [ "$(calls '^fsck')" = 'fsck.vfat -n /dev/vda1' ]
}

@test "install_nixos: without script, it still installs" {
    partitioned
    HIDE=script sys 'HOST=desk FULL=1; install_nixos'
    [ "$status" -eq 0 ]
    [ "$(calls '^nixos-install' | wc -l)" -eq 1 ]
    [ ! -e "$LOGS/nixos-install-1.log" ]
}

@test "install_nixos: a system built elsewhere is only put in place" {
    partitioned
    system_built_elsewhere
    sys 'HOST=desk ELSEWHERE=1; install_nixos'
    [ "$status" -eq 0 ]
    [[ $output == *"Putting it in place: the boot loader and the first generation."* ]]
    [ "$(install_args)" = "--system /nix/store/abc-system --root $TARGET --no-root-passwd --no-channel-copy --max-jobs auto --cores 0" ]
}

@test "install_nixos: with little RAM, fewer builds at once" {
    partitioned
    ram 8000000
    sys 'HOST=desk FULL=1; install_nixos'
    [[ $output == *"With 7 GB of RAM: 1 build(s) at a time, 4 thread(s) each."* ]]
    [[ $(install_args) == *"--max-jobs 1 --cores 4" ]]
}

@test "install_nixos: with very little RAM and two CPUs" {
    partitioned
    ram 3000000
    NPROC=2 sys 'HOST=desk FULL=1; install_nixos'
    [[ $output == *"With 2 GB of RAM: 1 build(s) at a time, 2 thread(s) each."* ]]
}

@test "install_nixos: the first failure shows its first error and retries by itself" {
    partitioned
    printf 'building foo\nerror: builder for foo failed\n       last line of its log\nerror: 1 dependencies of bar failed\n' >"$T/out/nixos-install.failed"
    fails nixos-install 1
    sys 'HOST=desk FULL=1; install_nixos'
    [ "$status" -eq 0 ]
    [[ $output == *"nixos-install stopped or failed."* ]]
    [[ $output == *"The first error (the ones after it on screen are what needed this to build):"* ]]
    [[ $output == *"      error: builder for foo failed"* ]]
    [[ $output == *"All of this attempt's output: $LOGS/nixos-install-1.log"* ]]
    [[ $output == *"Trying again once by itself; it keeps what's already downloaded and built."* ]]
    [ "$(calls '^nixos-install' | wc -l)" -eq 2 ]
    [ -f "$LOGS/nixos-install-2.log" ]
}

@test "install_nixos: a build killed for lack of memory: one at a time from there, with half the threads" {
    partitioned
    echo 'Out of memory: Killed process 123 (cc1plus)' >"$T/out/journalctl.1"
    fails nixos-install 1
    sys 'HOST=desk FULL=1; install_nixos'
    [ "$status" -eq 0 ]
    [[ $output == *"The kernel reported, meanwhile:"* ]]
    [[ $output == *"      Out of memory: Killed process 123 (cc1plus)"* ]]
    [[ $output == *"A build was killed for lack of memory. From here on: one build at a time, 4 thread(s)."* ]]
    [ "$(install_args | tail -n 1 | grep -o -- '--max-jobs.*')" = '--max-jobs 1 --cores 4' ]
    [ "$(cat "$LOGS/kernel-1.log")" = 'Out of memory: Killed process 123 (cc1plus)' ]
}

@test "install_nixos: out of memory with one thread left stays at one" {
    partitioned
    ram 3000000
    echo 'Out of memory: Killed process 123 (cc1plus)' >"$T/out/journalctl.1"
    fails nixos-install 1
    NPROC=1 sys 'HOST=desk FULL=1; install_nixos'
    [[ $output == *"one build at a time, 1 thread(s)."* ]]
}

@test "install_nixos: a second failure asks; no stops, leaving it to --resume" {
    partitioned
    fails nixos-install 1 1
    ANSWERS='n' sys 'HOST=desk FULL=1; install_nixos'
    [ "$status" -eq 1 ]
    [[ $output == *"Stopped. The new system stays mounted at $TARGET: \`sudo fresh-install --resume\` carries on from here"* ]]
    [ "$(calls '^nixos-install' | wc -l)" -eq 2 ]
}

@test "install_nixos: Ctrl+C isn't retried without asking; yes tries again" {
    partitioned
    fails nixos-install 130
    ANSWERS='' sys 'HOST=desk FULL=1; install_nixos'
    [ "$status" -eq 0 ]
    [[ $output != *"Trying again once by itself"* ]]
    [ "$(calls '^nixos-install' | wc -l)" -eq 2 ]
}

@test "install_nixos: attempts are numbered on from a stopped install's" {
    partitioned
    mkdir -p "$LOGS"
    : >"$LOGS/nixos-install-1.log"
    : >"$LOGS/nixos-install-2.log"
    sys 'HOST=desk FULL=1; install_nixos'
    [ -f "$LOGS/nixos-install-3.log" ]
}

@test "install_nixos: a boot partition unmounted meanwhile is mounted again first" {
    partitioned
    sed -i "\\#^$TARGET/boot|#d" "$T/mounts"
    sys 'HOST=desk FULL=1 BOOT_DEV=/dev/vda1 BOOT_OPTS=rw; install_nixos'
    [ "$status" -eq 0 ]
    [ "$(calls '^mount ' | head -n 1)" = "mount -t vfat -o rw /dev/vda1 $TARGET/boot" ]
}

@test "install_nixos: a boot partition found damaged after the install is made again, and the install redone" {
    partitioned
    fails fsck.vfat 1
    sys 'HOST=desk FULL=1; install_nixos'
    [ "$status" -eq 0 ]
    [[ $output == *"nixos-install finished, but the boot partition isn't sound (fsck found errors in it)"* ]]
    [[ $output == *"Made the boot partition's filesystem again; nothing else is redone. Trying again."* ]]
    [ "$(calls '^mkfs.vfat' | wc -l)" -eq 1 ]
    [ "$(calls '^nixos-install' | wc -l)" -eq 2 ]
    [ "$(wc -l <"$LOGS/boot-partition-rebuilt")" -eq 1 ]
}

@test "install_nixos: damaged a second time, it asks; no leaves a finished install as it is" {
    partitioned
    fails fsck.vfat 1 1
    ANSWERS='n' sys 'HOST=desk FULL=1; install_nixos'
    [ "$status" -eq 0 ]
    [[ $output == *"Left as it is."* ]]
    [ "$(calls '^mkfs.vfat' | wc -l)" -eq 1 ]
    ANSWERS='' sys 'HOST=desk FULL=1; install_nixos'
    [ "$status" -eq 0 ]
}

@test "install_nixos: damaged a second time, yes makes it again" {
    partitioned
    fails fsck.vfat 1 1
    ANSWERS='y' sys 'HOST=desk FULL=1; install_nixos'
    [ "$status" -eq 0 ]
    [ "$(calls '^mkfs.vfat' | wc -l)" -eq 2 ]
    [ "$(calls '^nixos-install' | wc -l)" -eq 3 ]
}

@test "install_nixos: a boot partition that broke during the install is why the boot loader failed" {
    partitioned ro
    fails nixos-install 1
    sys 'HOST=desk FULL=1; install_nixos'
    [ "$status" -eq 0 ]
    [[ $output == *"The boot partition's filesystem broke (the kernel found it damaged and made it read-only), so the boot loader couldn't be installed."* ]]
    [ "$(calls '^mkfs.vfat' | wc -l)" -eq 1 ]
    [ "$(calls '^nixos-install' | wc -l)" -eq 2 ]
}

@test "install_nixos: breaking again in a failed install, and not made again, it's theirs to say what's next" {
    partitioned ro
    # Read-only again by the time each attempt ends.
    echo 'sed -i "s#^\($TARGET/boot|.*|\)rw\$#\1ro#" "$T/mounts"' >"$T/hook/nixos-install"
    fails nixos-install 1 1
    ANSWERS=$'n\nn\n' sys 'HOST=desk FULL=1; install_nixos'
    [ "$status" -eq 1 ]
    [[ $output == *"That's the boot partition damaged 2 times. Make it again and retry?"* || "$(calls '^mkfs.vfat' | wc -l)" -eq 1 ]]
    [[ $output == *"Stopped. The new system stays mounted"* ]]
    [ "$(calls '^mkfs.vfat' | wc -l)" -eq 1 ]
}

# --- --resume ---------------------------------------------------------------------------

@test "save_state: what a resumed install needs, for root only" {
    sys 'HOST=desk USERNAME=tester DISK=/dev/vda USER_HASH="\$y\$abc def" PERSONAL_FOUND="env, npmrc"; save_state
         stat -c %a "$WORK/state"; HOST="" USER_HASH=""; source "$WORK/state"; echo "$HOST|$USER_HASH|$PERSONAL_FOUND|$CONFIG_DIR"'
    [ "$output" = "600"$'\n''desk|$y$abc def|env, npmrc|'"$WORK/config" ]
}

@test "resume: carries on from nixos-install, to the end" {
    partitioned
    sys 'HOST=desk USERNAME=tester DISK=/dev/vda USER_HASH=hashU ROOT_HASH=hashR AGE_KEY=x; save_state'
    ANSWERS='n' sys 'resume'
    [ "$status" -eq 0 ]
    [[ $output == *"Resuming the install of desk on /dev/vda"* ]]
    [[ $output == *"Set for tester and root."* ]]
    [[ $output == *"/home/tester/.succubi-os: the config as installed (the copy had no .git)."* ]]
    [[ $output == *"Not rebooting."* ]]
    [ "$(cat "$T/chpasswd")" = $'tester:hashU\nroot:hashR' ]
}

@test "resume: --build-elsewhere can be added to an install that began without" {
    partitioned
    system_built_elsewhere
    sys 'HOST=desk USERNAME=tester DISK=/dev/vda; save_state'
    ANSWERS='n' sys 'ELSEWHERE=1; resume'
    [ "$status" -eq 0 ]
    [[ $(install_args) == "--system /nix/store/abc-system "* ]]
}

@test "resume: nothing to resume, or nothing left to resume on" {
    sys resume
    [ "$status" -eq 1 ]
    [[ $output == *"Nothing to resume: no install got past partitioning in this live session"* ]]
    sys 'HOST=desk USERNAME=tester DISK=/dev/vda; save_state'
    sys resume
    [ "$status" -eq 1 ]
    [[ $output == *"$TARGET isn't mounted anymore, so there's nothing to resume"* ]]
    partitioned
    rm -r "$WORK/config"
    sys resume
    [ "$status" -eq 1 ]
    [[ $output == *"$WORK/config is gone; run fresh-install from the start."* ]]
}

# --- After nixos-install -------------------------------------------------------------------

@test "set_passwords: typed again inside the new system when they can't be set from here" {
    fails chpasswd 1
    fails nixos-enter 1
    sys 'USERNAME=tester USER_HASH=u ROOT_HASH=r; set_passwords'
    [ "$status" -eq 0 ]
    [[ $output == *"Couldn't set them from here; type them again:"* ]]
    [ "$(calls '^nixos-enter')" = "nixos-enter --root $TARGET -c passwd tester"$'\n'"nixos-enter --root $TARGET -c passwd tester"$'\n'"nixos-enter --root $TARGET -c passwd root" ]
}

new_system() {
    mkdir -p "$TARGET/etc"
    echo "tester:x:$(id -u):$(id -g)::/home/tester:/bin/sh" >"$TARGET/etc/passwd"
}

@test "place_config: ~/.succubi-os with its history, and the new machine's files made known to git" {
    new_system
    git -C "$WORK/repo" init --quiet
    git -C "$WORK/repo" add -A
    git -C "$WORK/repo" commit --quiet -m first
    mkdir "$WORK/config/hosts/new-box"
    echo '{ }' >"$WORK/config/hosts/new-box/variables.nix"
    echo '# patched' >>"$WORK/config/hosts/desk/variables.nix"
    # The copy that was built has the lock that pins the OS on the stick.
    echo '{ "built": true }' >"$WORK/config/flake.lock"
    sys 'USERNAME=tester; place_config'
    [ "$status" -eq 0 ]
    [[ $output == *"/home/tester/.succubi-os: the config with its history; \`git status\` and \`git diff\` there show what this script changed."* ]]
    n=$TARGET/home/tester/.succubi-os
    [ "$(stat -c %a "$TARGET/home/tester")" = 700 ]
    [ "$(git -C "$n" ls-files hosts/new-box)" = hosts/new-box/variables.nix ]
    # Its own lock stays: which commit of the OS its machines run is its owner's.
    [ "$(git -C "$n" status --porcelain | sort)" = $' A hosts/new-box/variables.nix\n M hosts/desk/variables.nix' ]
    [ "$(cat "$n/flake.lock")" = '{ "own": true }' ]
    # The commit, for the bar's count: the system built from a copy
    # without .git doesn't know it. With what the install changed on top.
    [ "$(cat "$TARGET/home/tester/.local/state/succubi-updates/deployed")" = "$(git -C "$WORK/repo" rev-parse HEAD)-dirty" ]
    [ "$(stat -c %a "$TARGET/home/tester/.local/state")" = 755 ]
    [ "$(calls '^chown')" = "chown -R $(id -u):$(id -g) $n"$'\n'"chown $(id -u):$(id -g) $TARGET/home/tester/.local/state/succubi-updates/deployed" ]
}

@test "place_config: a config with its history and nothing changed is deployed as its commit" {
    new_system
    git -C "$WORK/repo" init --quiet
    git -C "$WORK/repo" add -A
    git -C "$WORK/repo" commit --quiet -m first
    sys 'USERNAME=tester; place_config'
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET/home/tester/.local/state/succubi-updates/deployed")" = "$(git -C "$WORK/repo" rev-parse HEAD)" ]
}

# new_config: what copy_source and choose_host leave of a config made
# from the template: one machine, and the lock it was built with.
new_config() {
    rm -rf "$WORK/repo" "$WORK/config"
    mkdir -p "$WORK/repo/hosts"
    cp "$OS_DIR/templates/config/flake.nix" "$OS_DIR/templates/config/.gitignore" "$WORK/repo/"
    cp -r "$WORK/repo" "$WORK/config"
    mkdir "$WORK/config/hosts/box"
    cp "$OS_DIR"/hosts/example/* "$WORK/config/hosts/box/"
    echo '{ "built": true }' >"$WORK/config/flake.lock"
}

@test "place_config: a new config becomes a git repo with one commit, the machine as installed" {
    new_system
    new_config
    # As on the ISO: git has been told no name to commit under.
    unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
    sys 'USERNAME=tester HOST=box NEW_CONFIG=1 LOCK_PINNED=1; place_config'
    [ "$status" -eq 0 ]
    n=$TARGET/home/tester/.succubi-os
    [[ $output == *"/home/tester/.succubi-os: this machine's config, a new git repo. The settings window and \`deploy\` work from it."* ]]
    [ "$(git -C "$n" log --format='%s|%an|%ae')" = 'box, as installed|SuccubiOS|succubios@localhost' ]
    [ "$(git -C "$n" branch --show-current)" = main ]
    [ -z "$(git -C "$n" status --porcelain)" ]
    [ "$(git -C "$n" ls-files | sort | paste -sd' ' -)" = '.gitignore flake.lock flake.nix hosts/box/hardware-configuration.nix hosts/box/user.json hosts/box/variables.nix' ]
    # The lock it was built with: the first deploy goes on from this system.
    [ "$(cat "$n/flake.lock")" = '{ "built": true }' ]
    [ "$(cat "$TARGET/home/tester/.local/state/succubi-updates/deployed")" = "$(git -C "$n" rev-parse HEAD)" ]
}

@test "place_config: a lock that only this stick can follow isn't the new config's" {
    new_system
    new_config
    sys 'USERNAME=tester HOST=box NEW_CONFIG=1 LOCK_PINNED=0; place_config'
    [ "$status" -eq 0 ]
    n=$TARGET/home/tester/.succubi-os
    [ ! -e "$n/flake.lock" ]
    [ -z "$(git -C "$n" status --porcelain)" ]
}

@test "place_config: a new config without git to make it a repo says what to do" {
    new_system
    new_config
    fails nix-git 1
    HIDE=git sys 'USERNAME=tester HOST=box NEW_CONFIG=1 LOCK_PINNED=1; place_config'
    [ "$status" -eq 0 ]
    [[ $output == *"Couldn't make ~/.succubi-os a git repo; in it, before the first \`deploy\`: git init -b main && git add -A && git commit -m \"box, as installed\""* ]]
    [ -f "$TARGET/home/tester/.succubi-os/hosts/box/variables.nix" ]
    [ ! -e "$TARGET/home/tester/.local/state/succubi-updates/deployed" ]
}

@test "place_config: without history, and why" {
    new_system
    sys 'USERNAME=tester; place_config; NO_HISTORY=1; place_config'
    [[ $output == *"/home/tester/.succubi-os: the config as installed (the copy had no .git)."* ]]
    [[ $output == *"/home/tester/.succubi-os: the config as installed, without git history (the copy's .git pointed at a repo outside it)."* ]]
    [ -f "$TARGET/home/tester/.succubi-os/flake.nix" ]
    [ ! -e "$TARGET/home/tester/.succubi-os/.git" ]
    [ ! -e "$TARGET/home/tester/.local/state/succubi-updates/deployed" ]
}

@test "place_config: a git that can't take the new files, and a system without the user" {
    new_system
    mkdir "$WORK/repo/.git"
    sys 'USERNAME=tester; place_config'
    [ "$status" -eq 0 ]
    [[ $output == *"Couldn't tell git about the new files in ~/.succubi-os; \`git add\` them there before the first \`deploy\`."* ]]
    sys 'USERNAME=nobody-here; place_config'
    [ "$status" -eq 0 ]
    [[ $output == *"No user nobody-here in the new system, so no ~/.succubi-os."* ]]
}

@test "carry_network_connections: the ones made in the ISO" {
    sys 'carry_network_connections; echo "rc=$?"'
    [ "$output" = 'rc=0' ]
    echo wifi >"$ROOTFS/etc/NetworkManager/system-connections/home wifi.nmconnection"
    echo wired >"$ROOTFS/etc/NetworkManager/system-connections/wired.nmconnection"
    sys carry_network_connections
    [[ $output == *"Carried over network connections: home wifi wired"* ]]
    [ "$(stat -c %a "$TARGET/etc/NetworkManager/system-connections/home wifi.nmconnection")" = 600 ]
}

@test "set_next_boot: the new install's boot entry is the next boot" {
    partitioned
    printf 'BootCurrent: 0001\nBoot0001* USB stick\tPciRoot(0x0)/USB(1,0)\nBoot0003* Linux Boot Manager\tHD(1,GPT,1111-aaaa,0x800,0x100000)/File(\\EFI\\systemd\\systemd-bootx64.efi)\n' >"$T/out/efibootmgr.1"
    sys set_next_boot
    [[ $output == *"The next boot goes to the new install."* ]]
    [ "$(calls '^efibootmgr' | tail -n 1)" = 'efibootmgr -q -n 0003' ]
}

@test "set_next_boot: left alone when there's no entry for it, or no way to tell" {
    partitioned
    echo 'Boot0001* USB stick' >"$T/out/efibootmgr.1"
    sys 'set_next_boot; echo "rc=$?"'
    [ "$output" = 'rc=0' ]
    # The firmware refuses; no PARTUUID; no such device; nothing mounted; no efibootmgr.
    rm -r "$T/count"
    printf 'Boot0003* Linux\tHD(1,GPT,1111-aaaa)\n' >"$T/out/efibootmgr.1"
    fails efibootmgr 0 1
    sys 'set_next_boot; echo "rc=$?"'
    [ "$output" = 'rc=0' ]
    sed -i 's/1111-AAAA//' "$T/disks"
    sys 'set_next_boot; echo "rc=$?"'
    [ "$output" = 'rc=0' ]
    : >"$T/disks"
    sys 'set_next_boot; echo "rc=$?"'
    [ "$output" = 'rc=0' ]
    : >"$T/mounts"
    sys 'set_next_boot; echo "rc=$?"'
    [ "$output" = 'rc=0' ]
    HIDE=efibootmgr sys 'set_next_boot; echo "rc=$?"'
    [ "$output" = 'rc=0' ]
    [ "$(calls '^efibootmgr -q' | wc -l)" -eq 1 ]
}

@test "unmount_install: the new system's swap, mounts and encrypted volumes" {
    partitioned
    printf '%s file 100 0 -2\n' "$TARGET/swap/swapfile" >>"$ROOTFS/proc/swaps"
    sys 'DISK=/dev/vda; unmount_install'
    [ "$status" -eq 0 ]
    [ "$(calls '^(sync|swapoff|umount|cryptsetup)')" = "sync "$'\n'"swapoff $TARGET/swap/swapfile"$'\n'"umount -R $TARGET"$'\n'"cryptsetup close /dev/mapper/root" ]
    [ ! -s "$T/mounts" ]
}

@test "install_trouble: what went wrong on the way, said again at the end" {
    sys 'install_trouble; echo "rc=$?"'
    [ "$output" = 'rc=0' ]
    mkdir -p "$LOGS"
    : >"$LOGS/nixos-install-1.log"
    sys install_trouble
    [ -z "$output" ]
    : >"$LOGS/nixos-install-2.log"
    printf 'once\ntwice\n' >"$LOGS/boot-partition-rebuilt"
    sys install_trouble
    [[ $output == *"nixos-install took 2 tries."* ]]
    [[ $output == *"The boot partition's filesystem was damaged during the install (2 time(s)) and made again."* ]]
}

@test "finish: what's left to do, then the reboot" {
    partitioned
    : >"$WORK/age-key.txt"
    ANSWERS='' sys 'DISK=/dev/vda AGE_KEY=$WORK/age-key.txt; finish'
    [ "$status" -eq 0 ]
    [[ $output == *"Still to do after the first boot (docs/installing.md)"* ]]
    [[ $output == *"Take the USB stick(s) out once the screen goes dark."* ]]
    [[ $output != *"Without the age key"* ]]
    [ ! -e "$WORK/age-key.txt" ]
    [ "$(calls '^(umount|reboot)')" = "umount -R $TARGET"$'\n'"reboot " ]
}

@test "finish: without the key, with tokens still on the stick, and not rebooting" {
    ANSWERS='n' sys 'DISK=/dev/vda PERSONAL_FOUND=env RECIPIENTS=age1made-up; finish'
    [[ $output == *"Without the age key, system/secrets and what needs it were left out"* ]]
    [[ $output == *"The stick still holds the tokens (env) in plain text, in personal-secrets/."* ]]
    [[ $output == *"Not rebooting. The new system is still mounted at $TARGET"* ]]
    [ -z "$(calls '^reboot')" ]
    # A config with no secrets has no key to miss.
    ANSWERS='n' sys 'DISK=/dev/vda; finish'
    [[ $output != *"Without the age key"* ]]
}
