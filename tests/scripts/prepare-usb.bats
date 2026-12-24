#!/usr/bin/env bats
# prepare-usb.sh --folder: what NIXCFG holds, written to a plain folder.
# That takes no root and no stick, so the script runs as it is, with no
# stand-ins: from a made-up repo it's copied into, with a file as the ISO.

load helpers

setup() {
    common_setup
    repo=$T/repo
    mkdir -p "$repo/installer" "$repo/modules"
    cp "$PREPARE_USB" "$repo/prepare-usb.sh"
    echo '{ }' >"$repo/flake.nix"
    echo 'echo installing' >"$repo/fresh-install.sh"
    echo '{ }' >"$repo/modules/default.nix"
    echo 'What goes in here.' >"$repo/installer/personal-secrets-README.txt"
    ln -s /nix/store/x "$repo/result"
    : >"$T/installer.iso"
    out=$T/out
}

# prepare ARGS...: the script, writing to $out.
prepare() { run bash "$repo/prepare-usb.sh" --folder "$out" "$@"; }

# old_copy: the repo as a folder made before has it, under its old name:
# older files (of another size: the copy skips a file whose size and time
# are the repo's), and one the repo no longer has.
old_copy() {
    mkdir -p "$out/nixos"
    echo '{ description = "older"; }' >"$out/nixos/flake.nix"
    echo 'echo installing, as it used to' >"$out/nixos/fresh-install.sh"
    echo '{ }' >"$out/nixos/gone.nix"
}

@test "--folder: the ISO, the repo in succubi-os/ and personal-secrets/, and what to do with them" {
    prepare --iso "$T/installer.iso" --no-key
    [ "$status" -eq 0 ]
    [ "$(LC_ALL=C ls "$out")" = "installer.iso
personal-secrets
succubi-os" ]
    cmp "$repo/flake.nix" "$out/succubi-os/flake.nix"
    cmp "$repo/fresh-install.sh" "$out/succubi-os/fresh-install.sh"
    cmp "$repo/modules/default.nix" "$out/succubi-os/modules/default.nix"
    [ ! -e "$out/succubi-os/result" ] && [ ! -L "$out/succubi-os/result" ]
    [ ! -e "$out/succubi-os/key.txt" ]
    [ "$(cat "$out/personal-secrets/README.txt")" = 'What goes in here.' ]
    [[ $output == *"  2. Copy succubi-os/ and personal-secrets/ to the top of a second stick, FAT32 or exFAT,"* ]]
    [[ $output == *"     labelled NIXCFG."* ]]
    [[ $output == *"sudo mount -o ro /dev/disk/by-label/NIXCFG /mnt && sudo bash /mnt/succubi-os/fresh-install.sh"* ]]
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

@test "--config-only: the copy follows the repo, and personal-secrets/ keeps what was put in it" {
    prepare --iso "$T/installer.iso" --no-key
    echo token >"$out/personal-secrets/env"
    echo '{ description = "changed"; }' >"$repo/flake.nix"
    rm "$repo/modules/default.nix"
    prepare --config-only --no-key
    [ "$status" -eq 0 ]
    cmp "$repo/flake.nix" "$out/succubi-os/flake.nix"
    [ ! -e "$out/succubi-os/modules/default.nix" ]
    [ "$(cat "$out/personal-secrets/env")" = token ]
    [[ $output == *"    personal-secrets/ holds: env (in plain text)."* ]]
}

@test "--config-only: a folder from when the copy was nixos/ has it renamed, then refreshed" {
    old_copy
    mkdir -p "$out/personal-secrets"
    echo token >"$out/personal-secrets/env"
    was=$(stat -c %i "$out/nixos")
    prepare --config-only --no-key
    [ "$status" -eq 0 ]
    [ ! -e "$out/nixos" ]
    # The same folder under its new name, not a second copy.
    [ "$(stat -c %i "$out/succubi-os")" = "$was" ]
    cmp "$repo/flake.nix" "$out/succubi-os/flake.nix"
    cmp "$repo/fresh-install.sh" "$out/succubi-os/fresh-install.sh"
    [ ! -e "$out/succubi-os/gone.nix" ]
    [ "$(cat "$out/personal-secrets/env")" = token ]
    [[ $output == *"    nixos/, the copy's folder under its old name, is succubi-os/ now."* ]]
}

@test "--config-only: with the copy under both names, the old one goes" {
    prepare --iso "$T/installer.iso" --no-key
    old_copy
    was=$(stat -c %i "$out/succubi-os")
    prepare --config-only --no-key
    [ "$status" -eq 0 ]
    [ ! -e "$out/nixos" ]
    [ "$(stat -c %i "$out/succubi-os")" = "$was" ]
    cmp "$repo/flake.nix" "$out/succubi-os/flake.nix"
    [ ! -e "$out/succubi-os/gone.nix" ]
    [[ $output == *"under its old name"* ]]
}

@test "--config-only: a nixos/ that isn't a copy of the repo is left alone" {
    # A copy has flake.nix and fresh-install.sh: one folder with only the
    # first, then one with only the second.
    mkdir -p "$out/nixos" "$T/other/nixos"
    echo mine >"$out/nixos/notes.txt"
    echo '{ }' >"$out/nixos/flake.nix"
    prepare --config-only --no-key
    [ "$status" -eq 0 ]
    [ "$(cat "$out/nixos/notes.txt")" = mine ]
    [ "$(cat "$out/nixos/flake.nix")" = '{ }' ]
    [ -f "$out/succubi-os/fresh-install.sh" ]
    [[ $output != *"under its old name"* ]]

    echo 'echo theirs' >"$T/other/nixos/fresh-install.sh"
    run bash "$repo/prepare-usb.sh" --folder "$T/other" --config-only --no-key
    [ "$status" -eq 0 ]
    [ "$(cat "$T/other/nixos/fresh-install.sh")" = 'echo theirs' ]
    [[ $output != *"under its old name"* ]]
}

@test "--folder: the repo itself, called nixos in the folder written to, stays" {
    mv "$repo" "$HOME/nixos"
    run bash "$HOME/nixos/prepare-usb.sh" --folder "$HOME" --config-only --no-key
    [ "$status" -eq 0 ]
    [ -f "$HOME/nixos/prepare-usb.sh" ]
    [ -L "$HOME/nixos/result" ]
    cmp "$HOME/nixos/flake.nix" "$HOME/succubi-os/flake.nix"
    [[ $output != *"under its old name"* ]]
}

# --- the live ISO, from the repo's releases -------------------------------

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

@test "--release: with nothing published, it says so" {
    mkdir "$T/release"
    SUCCUBIOS_RELEASE_URL=file://$T/release prepare --release --no-key
    [ "$status" -eq 1 ]
    [[ $output == *"Couldn't get the live ISO"* ]]
}
