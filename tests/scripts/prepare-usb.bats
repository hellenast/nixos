#!/usr/bin/env bats
# prepare-usb.sh --folder: what NIXCFG holds, written to a plain folder.
# That takes no root and no stick, so the script runs as it is, with no
# stand-ins: from a made-up copy of the OS, with a made-up config repo to
# put along, and a file as the ISO.

load helpers

setup() {
    common_setup
    repo=$T/os
    mkdir -p "$repo/installer" "$repo/modules"
    cp "$PREPARE_USB" "$repo/prepare-usb.sh"
    echo '{ }' >"$repo/flake.nix"
    echo 'echo installing' >"$repo/fresh-install.sh"
    echo '{ }' >"$repo/modules/default.nix"
    echo 'What goes in here.' >"$repo/installer/personal-secrets-README.txt"
    config=$HOME/.succubi-os
    config_repo "$config"
    : >"$T/installer.iso"
    out=$T/out
}

# config_repo DIR: a config repo, with a machine and a `result` link.
config_repo() {
    mkdir -p "$1/hosts/box"
    echo '{ inputs.succubi-os.url = "github:hellenast/succubi-os"; }' >"$1/flake.nix"
    echo '{ }' >"$1/hosts/box/variables.nix"
    ln -s /nix/store/x "$1/result"
}

# prepare ARGS...: the script, writing to $out.
prepare() { run bash "$repo/prepare-usb.sh" --folder "$out" "$@"; }

# os_copy DIR: a copy of the OS as a stick made before has it, with the
# machines inside.
os_copy() {
    mkdir -p "$1/hosts/box"
    echo '{ description = "the OS, older"; }' >"$1/flake.nix"
    echo 'echo installing, as it used to' >"$1/fresh-install.sh"
}

@test "--folder: the ISO, the config repo in succubi-os/ and personal-secrets/, and what to do with them" {
    prepare --iso "$T/installer.iso" --no-key
    [ "$status" -eq 0 ]
    [ "$(LC_ALL=C ls "$out")" = "installer.iso
personal-secrets
succubi-os" ]
    cmp "$config/flake.nix" "$out/succubi-os/flake.nix"
    cmp "$config/hosts/box/variables.nix" "$out/succubi-os/hosts/box/variables.nix"
    [ ! -e "$out/succubi-os/result" ] && [ ! -L "$out/succubi-os/result" ]
    [ ! -e "$out/succubi-os/key.txt" ]
    # The OS isn't what goes along: the ISO brings it.
    [ ! -e "$out/succubi-os/fresh-install.sh" ]
    [ "$(cat "$out/personal-secrets/README.txt")" = 'What goes in here.' ]
    [[ $output == *"of config, from $config."* ]]
    [[ $output == *"  2. Copy succubi-os/ and personal-secrets/ to the top of a second stick, FAT32 or exFAT,"* ]]
    [[ $output == *"     labelled NIXCFG."* ]]
    [[ $output == *"       sudo nix --extra-experimental-features 'nix-command flakes' run github:hellenast/succubi-os#fresh-install"* ]]
    [[ $output == *"After changing the config: bash $repo/prepare-usb.sh --folder $out --config-only"* ]]
}

@test "--folder --key: the age key goes next to flake.nix, for its owner only" {
    fake_key >"$T/key.txt"
    prepare --iso "$T/installer.iso" --key "$T/key.txt"
    [ "$status" -eq 0 ]
    cmp "$T/key.txt" "$out/succubi-os/key.txt"
    [ "$(stat -c %a "$out/succubi-os/key.txt")" = 600 ]
    [[ $output == *"Age key copied (succubi-os/key.txt): keep it safe"* ]]
    [[ $output == *"labelled NIXCFG (succubi-os/key.txt is the age key: keep it safe)."* ]]
}

@test "--config DIR: that config repo goes along, instead of ~/.succubi-os" {
    config_repo "$T/theirs"
    echo '{ theirs = true; }' >"$T/theirs/hosts/box/variables.nix"
    prepare --iso "$T/installer.iso" --no-key --config "$T/theirs"
    [ "$status" -eq 0 ]
    cmp "$T/theirs/hosts/box/variables.nix" "$out/succubi-os/hosts/box/variables.nix"
    [[ $output == *"of config, from $T/theirs."* ]]
}

@test "--config DIR: a folder that isn't a config repo, the OS included, is refused" {
    mkdir "$T/empty"
    prepare --iso "$T/installer.iso" --no-key --config "$T/empty"
    [ "$status" -eq 1 ]
    [[ $output == *"$T/empty isn't a config repo"* ]]
    mkdir "$repo/hosts"
    echo '{ description = "succubi-os"; }' >"$repo/flake.nix"
    prepare --iso "$T/installer.iso" --no-key --config "$repo"
    [ "$status" -eq 1 ]
    [[ $output == *"$repo isn't a config repo"* ]]
    [ ! -e "$out" ]
}

@test "no config repo: only personal-secrets/ goes along, for a new machine, and no key" {
    rm -rf "$config"
    fake_key >"$T/key.txt"
    prepare --iso "$T/installer.iso" --key "$T/key.txt"
    [ "$status" -eq 0 ]
    [ "$(LC_ALL=C ls "$out")" = "installer.iso
personal-secrets" ]
    [[ $output == *"No config repo in ~/.succubi-os: this installs a new machine, with a new config of its own (--config DIR puts one along)."* ]]
    [[ $output == *"  2. Copy personal-secrets/ to the top of a second stick, FAT32 or exFAT,"* ]]
    [[ $output != *"Age key"* ]]
    [[ $output != *"After changing the config"* ]]
}

@test "--no-config: the same, with a config repo in ~/.succubi-os" {
    prepare --iso "$T/installer.iso" --no-config
    [ "$status" -eq 0 ]
    [ ! -e "$out/succubi-os" ]
    [[ $output == *"No config repo: this installs a new machine"* ]]
    prepare --no-config --config "$config"
    [ "$status" -eq 1 ]
    [[ $output == *"--config and --no-config: pick one."* ]]
}

@test "--config-only: the copy follows the config, and personal-secrets/ keeps what was put in it" {
    prepare --iso "$T/installer.iso" --no-key
    echo token >"$out/personal-secrets/env"
    echo '{ description = "succubi-os, changed"; }' >"$config/flake.nix"
    rm "$config/hosts/box/variables.nix"
    prepare --config-only --no-key
    [ "$status" -eq 0 ]
    cmp "$config/flake.nix" "$out/succubi-os/flake.nix"
    [ ! -e "$out/succubi-os/hosts/box/variables.nix" ]
    [ "$(cat "$out/personal-secrets/env")" = token ]
    [[ $output == *"    personal-secrets/ holds: env (in plain text)."* ]]
}

@test "--config-only: with no config repo there's nothing to refresh" {
    rm -rf "$config"
    prepare --config-only
    [ "$status" -eq 1 ]
    [[ $output == *"Nothing to refresh: no config repo in ~/.succubi-os (--config DIR gives one)."* ]]
    [ ! -e "$out" ]
}

@test "--folder: a copy of the OS where the config's copy goes is theirs to move, and one called nixos stays" {
    os_copy "$out/succubi-os"
    os_copy "$out/nixos"
    prepare --iso "$T/installer.iso" --no-key
    [ "$status" -eq 1 ]
    [[ $output == *"$out/succubi-os, where the config's copy goes, is a copy of the OS: move it away, or pick another folder."* ]]
    [ "$(cat "$out/succubi-os/fresh-install.sh")" = 'echo installing, as it used to' ]

    # With no config to copy, nothing goes there: both stay.
    prepare --iso "$T/installer.iso" --no-config
    [ "$status" -eq 0 ]
    [ -f "$out/succubi-os/fresh-install.sh" ]
    [ -f "$out/nixos/fresh-install.sh" ]
}

@test "--folder: never into the OS or the config repo, nor over the config repo itself" {
    run bash "$repo/prepare-usb.sh" --folder "$repo/out" --iso "$T/installer.iso" --no-key
    [ "$status" -eq 1 ]
    [[ $output == *"$repo/out is inside $repo: pick a folder outside it."* ]]
    run bash "$repo/prepare-usb.sh" --folder "$config/out" --iso "$T/installer.iso" --no-key
    [ "$status" -eq 1 ]
    [[ $output == *"$config/out is inside $config: pick a folder outside it."* ]]
    mkdir "$T/mine"
    config_repo "$T/mine/succubi-os"
    run bash "$repo/prepare-usb.sh" --folder "$T/mine" --iso "$T/installer.iso" --no-key --config "$T/mine/succubi-os"
    [ "$status" -eq 1 ]
    [[ $output == *"$T/mine/succubi-os, where the config's copy goes, is the config repo itself: pick another folder."* ]]
    [ -L "$T/mine/succubi-os/result" ]
}

@test "the stick: a copy of the OS from before, under either name, goes; a config stays without one to copy" {
    # What copy_config does on the mounted partition, which takes root:
    # fill_config with ON_STICK set, from the script's own text.
    stick=$T/stick
    os_copy "$stick/succubi-os"
    os_copy "$stick/nixos"
    mkdir -p "$stick/nixos-notes" && echo mine >"$stick/nixos-notes/a.txt"
    fill() {
        run bash -c '
            set -euo pipefail
            eval "$(sed -n "/^die()/,/^warn()/p; /^is_config()/,/^is_os_copy()/p; /^ON_STICK=/,/^# --- A virtual machine/p" "$1")"
            REPO=$2 CONFIG=$3 WITH_CONFIG=1 WITH_KEY=0 KEY=/nowhere ON_STICK=1
            fill_config "$4"' _ "$repo/prepare-usb.sh" "$repo" "$1" "$stick"
    }
    fill "$config"
    [ "$status" -eq 0 ]
    [[ $output == *"    succubi-os/ held a copy of the OS, from when the machines lived inside it: removed (the ISO brings the OS)."* ]]
    [[ $output == *"    nixos/ held a copy of the OS"* ]]
    [ ! -e "$stick/nixos" ]
    [ ! -e "$stick/succubi-os/fresh-install.sh" ]
    cmp "$config/flake.nix" "$stick/succubi-os/flake.nix"
    [ "$(cat "$stick/nixos-notes/a.txt")" = mine ]

    echo '{ description = "succubi-os, on the stick"; }' >"$stick/succubi-os/flake.nix"
    fill ''
    [ "$status" -eq 0 ]
    [[ $output == *"    No config repo to copy: the one already in succubi-os/ stays as it is."* ]]
    [ "$(cat "$stick/succubi-os/flake.nix")" = '{ description = "succubi-os, on the stick"; }' ]
}

# --- the live ISO, from the OS's releases -------------------------------

# release: a published live ISO in $T/release, as the workflow leaves it
# (.github/workflows/release-iso.yml): in parts, with the list of them.
release() {
    local name=succubios-live-x86_64-linux.iso
    mkdir -p "$T/release"
    head -c 5000 /dev/urandom >"$T/whole.iso"
    split -b 2000 -d -a 2 "$T/whole.iso" "$T/release/$name.part"
    (
        cd "$T/release"
        echo "# commit 0123456789abcdef0123456789abcdef01234567"
        echo "$(sha256sum <"$T/whole.iso" | cut -d' ' -f1)  $name"
        sha256sum "$name".part*
    ) >"$T/release/$name.sha256"
    export SUCCUBIOS_RELEASE_URL=file://$T/release
}

@test "--release: the live ISO comes in parts, each checked, joined into the ISO" {
    release
    prepare --release --no-key
    [ "$status" -eq 0 ]
    [[ $output == *"Downloading succubios-live-x86_64-linux.iso.part00"* ]]
    [[ $output == *"Joining the 3 parts"* ]]
    cmp "$T/whole.iso" "$out/succubios-live-x86_64-linux.iso"
    [ -z "$(find "$out" -name '*.part*')" ]
    [[ $output == *"The desktop starts, with a window to install it from"* ]]
}

@test "--release: an ISO already there with the right checksum isn't downloaded again" {
    release
    mkdir -p "$out"
    cp "$T/whole.iso" "$out/succubios-live-x86_64-linux.iso"
    prepare --release --no-key
    [ "$status" -eq 0 ]
    [[ $output == *"succubios-live-x86_64-linux.iso already downloaded"* ]]
    [[ $output != *"Downloading"* ]]
}

@test "--release: a part that isn't what the list says stops it, and the next run downloads only that one" {
    release
    cp "$T/release/succubios-live-x86_64-linux.iso.part01" "$T/good"
    echo damaged >"$T/release/succubios-live-x86_64-linux.iso.part01"
    prepare --release --no-key
    [ "$status" -eq 1 ]
    [[ $output == *"succubios-live-x86_64-linux.iso.part01 doesn't match its SHA-256"* ]]
    [ ! -e "$out/succubios-live-x86_64-linux.iso" ]

    cp "$T/good" "$T/release/succubios-live-x86_64-linux.iso.part01"
    prepare --release --no-key
    [ "$status" -eq 0 ]
    [[ $output != *"Downloading succubios-live-x86_64-linux.iso.part00"* ]]
    [[ $output == *"Downloading succubios-live-x86_64-linux.iso.part01"* ]]
    cmp "$T/whole.iso" "$out/succubios-live-x86_64-linux.iso"
}

@test "--release: it's the release named after the OS's version that's downloaded" {
    echo 9.8.7 >"$repo/VERSION"
    stub curl 'exit 22' # nothing is fetched: where it would be from is what's checked
    prepare --release --no-key
    [ "$status" -eq 1 ]
    [[ $output == *"Couldn't get the live ISO from https://github.com/hellenast/succubi-os/releases/download/v9.8.7 "* ]]
}

@test "--release: with nothing published, it says so" {
    mkdir "$T/release"
    SUCCUBIOS_RELEASE_URL=file://$T/release prepare --release --no-key
    [ "$status" -eq 1 ]
    [[ $output == *"Couldn't get the live ISO"* ]]
}
