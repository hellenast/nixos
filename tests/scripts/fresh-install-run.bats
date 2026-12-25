#!/usr/bin/env bats
# fresh-install.sh run whole, from its first check to the reboot, on a
# made-up machine: the questions in the order they're asked, and what a
# finished install leaves on the "disk".

load helpers
load system

setup() {
    common_setup
    fake_machine
    D=$ROOTFS/dev
    repo "$T/stick/succubi-os"
    disk "$D/vda" disk '' 500G 500000000000 'Virtual disk' virtio 0 0 '' '' '' ''
    ln -s "$D/vda" "$D/disk/by-id/virtio-DISK1"
    cat >"$T/out/nixos-generate-config" <<'NIX'
{ ... }:
{
  boot.initrd.availableKernelModules = [ "virtio_blk" ];
}
NIX
    W=$ROOTFS/root/fresh-install
}

# install ARGS: the installer itself, as root on a terminal, typing $ANSWERS.
# With --full here, the whole machine before the first boot: the core
# install is fresh-install-unattended.bats's.
install_run() {
    FAKE_TTY=1 PATH="$STUBS:$PATH" run bash "$INSTALLER" "$@" <<<"${ANSWERS-}"
}

# What's typed in a plain install of `desk`: installed for the user in
# user.json; not a laptop; remote access kept; Enter through the module
# picker's five groups; the password, twice; the same for root; YES; reboot.
plain=$'\n\n\n\n\n\n\n\nsecret\nsecret\n\nYES\n\n'

@test "a whole install: from the stick to the reboot" {
    mkdir "$T/stick/personal-secrets"
    echo 'TOKEN=abc' >"$T/stick/personal-secrets/env"
    echo wifi >"$ROOTFS/etc/NetworkManager/system-connections/home.nmconnection"
    ANSWERS=$plain install_run --full --host desk --disk "$D/vda" --age-key "$T/age-key.txt" "$T/stick"
    [ "$status" -eq 0 ]
    [[ $output == *"Fresh SuccubiOS install."* ]]
    [[ $output == *"Online."* ]]
    [[ $output == *"Using $T/stick/succubi-os, copied to $W."* ]]
    [[ $output == *"    Username   tester"* ]]
    [ ! -e "$TARGET/home/tester/.succubi-os/hosts/desk/user.json" ]
    [[ $output == *"Found it: $T/age-key.txt"* ]]
    [[ $output == *"Found on the stick, in personal-secrets/: env."* ]]
    [[ $output == *"hosts/desk/hardware-configuration.nix: generated for this machine."* ]]
    [[ $output == *"EVERYTHING ON $D/vda (500G Virtual disk, virtio) WILL BE ERASED:"* ]]
    [[ $output == *"Age key installed to /var/lib/sops-nix/key.txt."* ]]
    [[ $output == *"hosts/desk: sshHostKey pinned."* ]]
    [[ $output == *"Set for tester and root."* ]]
    [[ $output == *"Carried over network connections: home"* ]]
    [[ $output == *"Take the USB stick(s) out once the screen goes dark."* ]]

    # In order: the wipe, the install, the passwords, the reboot.
    [ "$(calls '^(nix run|nixos-install|chpasswd|reboot)' | cut -d' ' -f1-2)" = $'nix run\nnixos-install --flake\nchpasswd --root\nreboot ' ]
    [ "$(cat "$T/chpasswd")" = $'tester:hash-of-secret\nroot:hash-of-secret' ]
    [ "$(stat -c %a "$TARGET/var/lib/sops-nix/key.txt")" = 400 ]
    [ "$(cat "$TARGET/home/tester/.config/sops/incoming/env")" = 'TOKEN=abc' ]
    # ~/.succubi-os is the patched copy: the disk picked, the key pinned, no age key in it.
    v=$TARGET/home/tester/.succubi-os/hosts/desk/variables.nix
    grep -qF "disk = \"$D/disk/by-id/virtio-DISK1\";" "$v"
    grep -qF 'sshHostKey = "ssh-ed25519 AAAAFAKEKEY";' "$v"
    grep -q virtio_blk "$TARGET/home/tester/.succubi-os/hosts/desk/hardware-configuration.nix"
    [ ! -e "$W/age-key.txt" ]
    # Built with the lock that pins the OS on the stick; the config keeps its own.
    grep -q '"succubi-os"' "$W/config/flake.lock"
    [ "$(cat "$TARGET/home/tester/.succubi-os/flake.lock")" = '{ "own": true }' ]
}

@test "a whole install: no config anywhere: a new one, its first machine, and a git repo in the new home" {
    rm -r "$T/stick"
    mkdir "$T/stick"
    # The machine's name; no to "is that who it's for", then the four of
    # them; not a laptop; Enter through the module picker's groups; the
    # password, twice; the same for root; YES; reboot.
    INSTALLED_USER=maria ANSWERS=$'box\nn\nmaria\nMaria Silva\nAmerica/Sao_Paulo\npt_BR\n\n\n\n\n\n\nsecret\nsecret\n\nYES\n\n' \
        install_run --disk "$D/vda"
    [ "$status" -eq 0 ]
    [[ $output == *"No config repo on the drives: starting a new one, for a new machine."* ]]
    [[ $output == *"hosts/box: new, starting from SuccubiOS's standard settings."* ]]
    [[ $output == *"This config has no age-encrypted secrets/secrets.yaml, so no key to look for."* ]]
    [[ $output == *"Config    a new config"* ]]
    [[ $output == *"Age key   not needed"* ]]
    [[ $output != *"Remote access"* && $output != *"Without the age key"* ]]
    # The core now, built with the OS this installer is part of.
    [[ $(calls '^nix build') == *"$W/config#coreSystems.\"box\""* ]]
    [[ $(calls '^nix run') == "nix run path:$OS_DIR#disko -- "*" --flake $W/config#box" ]]
    n=$TARGET/home/maria/.succubi-os
    [ "$(git -C "$n" log --format=%s)" = 'box, as installed' ]
    [ -z "$(git -C "$n" status --porcelain)" ]
    [ "$(git -C "$n" ls-files | sort | paste -sd' ' -)" = '.gitignore flake.lock flake.nix hosts/box/hardware-configuration.nix hosts/box/user.json hosts/box/variables.nix' ]
    [ "$(jq -r .username "$n/hosts/box/user.json")" = maria ]
    grep -qF "disk = \"$D/disk/by-id/virtio-DISK1\";" "$n/hosts/box/variables.nix"
    grep -q virtio_blk "$n/hosts/box/hardware-configuration.nix"
    # What the standard machine leaves out, the new one does too.
    grep -q '"gaming/vr.nix"' "$n/hosts/box/variables.nix"
    [ "$(cat "$TARGET/home/maria/.local/state/succubi-updates/deployed")" = "$(git -C "$n" rev-parse HEAD)" ]
}

@test "a whole install: for someone else: their username on the passwords, the home and the machine's own user.json" {
    # No to "is that who it's for", then the three that are asked (not
    # the language); the rest as plain.
    INSTALLED_USER=maria ANSWERS=$'n\nmaria\nMaria Silva\nAmerica/Sao_Paulo\n'${plain#$'\n'} \
        install_run --full --host desk --disk "$D/vda" --age-key "$T/age-key.txt" "$T/stick"
    [ "$status" -eq 0 ]
    [[ $output == *"The language isn't asked: only English (United States) is supported at the moment."* ]]
    [[ $output == *"hosts/desk/user.json: maria (Maria Silva), America/Sao_Paulo, en_US.UTF-8."* ]]
    [[ $output == *"log in to the machine, as maria and as root,"* ]]
    [[ $output == *"User      maria"* ]]
    [[ $output == *"Set for maria and root."* ]]
    [ "$(cat "$T/chpasswd")" = $'maria:hash-of-secret\nroot:hash-of-secret' ]
    [ "$(jq -c . "$TARGET/home/maria/.succubi-os/hosts/desk/user.json")" = '{"username":"maria","userDescription":"Maria Silva","timeZone":"America/Sao_Paulo","defaultLocale":"en_US.UTF-8"}' ]
    # The shared one is as it came.
    cmp "$T/stick/succubi-os/user.json" "$TARGET/home/maria/.succubi-os/user.json"
    [ ! -e "$TARGET/home/tester" ]
}

@test "a whole install: no key, a different root password, modules changed after a failed evaluation" {
    fails nix-toplevel 1
    # ... the passwords: one for the user, no to "the same for root", one
    # for root. The evaluation fails: yes to changing the modules, Enter
    # through the groups again. Then YES, and no reboot.
    ANSWERS=$'\n\n\n\n\n\n\n\n\nuser-pw\nuser-pw\nn\nroot-pw\nroot-pw\n\n\n\n\n\n\nYES\nn\n' \
        install_run --full --host desk --disk "$D/vda" "$T/stick"
    [ "$status" -eq 0 ]
    [[ $output == *"Installing without system/secrets.nix and the modules that need it."* ]]
    [[ $output == *"It doesn't evaluate."* ]]
    [[ $output == *"Age key   none: system/secrets and what needs it are left out"* ]]
    [[ $output == *"Not rebooting."* ]]
    [ "$(cat "$T/chpasswd")" = $'tester:hash-of-user-pw\nroot:hash-of-root-pw' ]
    [ ! -e "$TARGET/var/lib/sops-nix/key.txt" ]
    grep -q '"system/secrets.nix"  # no age key found' "$TARGET/home/tester/.succubi-os/hosts/desk/variables.nix"
}

@test "a whole install: a configuration that doesn't evaluate can be given up on, with nothing written" {
    fails nix-toplevel 1
    ANSWERS=$'\n\n\n\n\n\n\n\nsecret\nsecret\n\nn\n' install_run --full --host desk --disk "$D/vda" --age-key "$T/age-key.txt" "$T/stick"
    [ "$status" -eq 1 ]
    [[ $output == *"Aborted: the configuration doesn't evaluate. The patched copy is in $W/config."* ]]
    [ -z "$(calls '^(nix run|nixos-install)')" ]
}

@test "a dry run: every question and check, then it stops before the disk" {
    FAKE_EUID=1000 TMPDIR=$T ANSWERS=$'\n\n\n\n\n\n\n\n\n' install_run --dry-run --host desk --age-key "$T/age-key.txt" "$T/stick"
    [ "$status" -eq 0 ]
    [[ $output == *"Dry run: it stops before touching any disk."* ]]
    [[ $output == *"It evaluates"* ]]
    [[ $output == *"Stopped before touching any disk. The patched config is in $T/fresh-install."* ]]
    [[ $output != *"Password for"* ]]
    [ -z "$(calls '^(nix run|nixos-install|mount|umount|chpasswd)')" ]
}

@test "--resume: an install stopped at nixos-install carries on, without questions or a wipe" {
    fails nixos-install 1 1
    # As the plain install, then no to trying nixos-install a third time.
    ANSWERS=${plain%$'\n\n'}$'\nn\n' install_run --full --host desk --disk "$D/vda" --age-key "$T/age-key.txt" "$T/stick"
    [ "$status" -eq 1 ]
    [[ $output == *"\`sudo fresh-install --resume\` carries on from here"* ]]
    rm "$LOG/calls"
    ANSWERS=$'\n' install_run --resume
    [ "$status" -eq 0 ]
    [[ $output == *"Resuming the install of desk on $D/vda"* ]]
    [[ $output == *"Set for tester and root."* ]]
    [ -z "$(calls '^nix run')" ]
    [ "$(cat "$T/chpasswd")" = $'tester:hash-of-secret\nroot:hash-of-secret' ]
    [ "$(calls '^reboot')" = 'reboot ' ]
}
