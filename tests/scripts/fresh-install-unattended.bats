#!/usr/bin/env bats
# fresh-install.sh as the live stick's install window runs it
# (installer/wizard): --describe, which says what there is to choose from,
# and --answers FILE, which installs with what was chosen and asks nothing.
# And the core install both lead to: the desktop itself before the first
# boot, the rest after it.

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
    # Not the stick, unless the test says so.
    export STICK_MARK=$T/offline-install
}

# answers JSON: the answers file, over what every install here gives.
answers() {
    jq -n --arg disk "$D/vda" --arg source "$T/stick" --argjson more "${1:-{\}}" \
        '{ source: $source, host: "desk", disk: $disk, password: "secret", luksPassphrase: "disk-secret" } + $more' >"$T/answers.json"
}

# unattended ARGS: the installer as the window starts it: root, no
# terminal, nothing typed.
unattended() {
    PATH="$STUBS:$PATH" run bash "$INSTALLER" "$@" </dev/null
}

modules_off_in() { sed -n '/disabledModules = \[/,/\];/p' "$1" | grep -oE '^ *"[^"]+"' | tr -d ' "'; }

# --- --answers ------------------------------------------------------------

@test "--answers: a whole install with nothing typed: the core now, the rest after the first boot" {
    answers
    unattended --answers "$T/answers.json"
    [ "$status" -eq 0 ]
    [[ $output == *"Using $T/stick/succubi-os, copied to $W."* ]]
    [[ $output == *"So does its core, the part installed before the first boot"* ]]
    [[ $output == *"The core of the system (the desktop itself) is downloaded and installed now"* ]]
    [[ $output == *"The core system: /nix/store/core-system"* ]]
    [[ $output == *"Set for tester and root."* ]]
    [[ $output == *"Ready: the new system starts at the next boot."* ]]
    # In order: the wipe, the core built into the new disk and installed
    # from there, the passwords. No reboot: whoever ran it does that.
    [ "$(calls '^(nix run|nix build|nixos-install|chpasswd|reboot)' | cut -d' ' -f1-2)" = $'nix run\nnix build\nnixos-install --system\nchpasswd --root' ]
    [[ $(calls '^nix build') == *"--store $TARGET "*"$W/config#coreSystems.\"desk\""* ]]
    # Online, the live system is asked on top of the binary caches.
    [[ $(calls '^nix build') == *"--extra-substituters auto?trusted=1"* ]]
    [[ $(calls '^nixos-install') == "nixos-install --system /nix/store/core-system --root $TARGET "* ]]
    [ "$(cat "$T/chpasswd")" = $'tester:hash-of-secret\nroot:hash-of-secret' ]
    # The passwords don't outlive the run.
    [ ! -e "$T/answers.json" ]
    grep -qF "disk = \"$D/disk/by-id/virtio-DISK1\";" "$TARGET/home/tester/.succubi-os/hosts/desk/variables.nix"
}

@test "--answers: each package that lands is counted, for a progress bar" {
    answers
    unattended --answers "$T/answers.json"
    [ "$status" -eq 0 ]
    [[ $output == *$'copying path \'/nix/store/one\' from \'auto\'...\n@@progress 1\n'* ]]
    [[ $output == *$'building \'/nix/store/two.drv\'...\n@@progress 2\n'* ]]
    [[ $output != *"@@total"* ]]
}

@test "--answers: on the live stick the count comes with how many there'll be" {
    echo 1234 >"$STICK_MARK"
    answers
    unattended --answers "$T/answers.json"
    [ "$status" -eq 0 ]
    [[ $output == *$'@@total 1234\n'* ]]
    [[ $output == *"is copied from this stick"* ]]
}

@test "progress_lines: an attempt after one that stopped counts on from what the disk already holds" {
    echo 1234 >"$STICK_MARK"
    mkdir -p "$TARGET/nix/store/aaa-bash" "$TARGET/nix/store/bbb-glibc" "$TARGET/nix/store/.links"
    : >"$TARGET/nix/store/ccc-system.drv"
    sys "printf '%s\n' \"copying path '/nix/store/ddd-zlib' to 'local'...\" 'something else' | progress_lines"
    [ "$status" -eq 0 ]
    [ "$output" = $'@@total 1234\n@@progress 2\ncopying path \'/nix/store/ddd-zlib\' to \'local\'...\n@@progress 3\nsomething else' ]
}

@test "--answers: the modules picked are the ones on, with what they need; the rest is switched off" {
    answers '{ "modules": ["gaming/steam.nix"] }'
    unattended --answers "$T/answers.json"
    [ "$status" -eq 0 ]
    v=$TARGET/home/tester/.succubi-os/hosts/desk/variables.nix
    off=$(modules_off_in "$v")
    [[ $off == *"desktop/flatpak.nix"* ]]
    [[ $off == *"gaming/vr.nix"* ]]
    [[ $off == *"apps/amazfit.nix"* ]]
    [[ $off != *"gaming/steam.nix"* ]]
    [[ $off != *"system/boot.nix"* ]]
    [[ $output == *"The rest (1 modules) is downloaded after the first login, by itself."* ]]
}

@test "--answers: a module that isn't one of the repo's stops it before anything is touched" {
    answers '{ "modules": ["gaming/nope.nix"] }'
    unattended --answers "$T/answers.json"
    [ "$status" -eq 1 ]
    [[ $output == *'modules has "gaming/nope.nix", which isn'"'"'t a module of SuccubiOS'* ]]
    [ -z "$(calls '^(nix run|nixos-install)')" ]
}

@test "--answers: for someone else, on another keyboard" {
    answers '{ "user": { "username": "maria", "name": "Maria Silva", "timeZone": "America/Sao_Paulo", "locale": "pt_BR" },
               "keyboard": { "layout": "br", "variant": "", "model": "abnt2", "console": "br-abnt2" },
               "rootPassword": "other" }'
    INSTALLED_USER=maria unattended --answers "$T/answers.json"
    [ "$status" -eq 0 ]
    [ "$(cat "$T/chpasswd")" = $'maria:hash-of-secret\nroot:hash-of-other' ]
    [ "$(jq -c . "$TARGET/home/maria/.succubi-os/hosts/desk/user.json")" = '{"username":"maria","userDescription":"Maria Silva","timeZone":"America/Sao_Paulo","defaultLocale":"pt_BR.UTF-8"}' ]
    v=$TARGET/home/maria/.succubi-os/hosts/desk/variables.nix
    grep -qF 'keyboardLayout = "br";' "$v"
    grep -qF 'keyboardVariant = "";' "$v"
    grep -qF 'keyboardModel = "abnt2";' "$v"
    grep -qF 'consoleKeyMap = "br-abnt2";' "$v"
}

@test "--answers: a new machine, made from one of the config's" {
    answers '{ "host": null, "newHost": { "name": "kitchen", "from": "lap" }, "laptop": false }'
    unattended --answers "$T/answers.json"
    [ "$status" -eq 0 ]
    v=$TARGET/home/tester/.succubi-os/hosts/kitchen/variables.nix
    grep -qF 'isLaptop = false;' "$v"
    grep -qF 'keyboardLayout = "br";' "$v"
    [[ $(calls '^nix build') == *'#coreSystems."kitchen"'* ]]
}

@test "--answers: a new machine's name that can't be a hostname stops it" {
    answers '{ "host": null, "newHost": { "name": "My PC", "from": "lap" } }'
    unattended --answers "$T/answers.json"
    [ "$status" -eq 1 ]
    [ -z "$(calls '^(nix run|nixos-install)')" ]
}

@test "--answers: without a disk it stops: nobody is there to pick one" {
    answers '{ "disk": null }'
    unattended --answers "$T/answers.json"
    [ "$status" -eq 1 ]
    [ -z "$(calls '^(nix run|nixos-install)')" ]
}

@test "--answers: without the disk's passphrase it stops before the wipe" {
    answers '{ "luksPassphrase": null }'
    unattended --answers "$T/answers.json"
    [ "$status" -eq 1 ]
    [[ $output == *'The answers file has no "luksPassphrase" for the disk'* ]]
    [ -z "$(calls '^(nix run|nixos-install)')" ]
}

@test "--answers: without a password it stops before the wipe" {
    answers '{ "password": null }'
    unattended --answers "$T/answers.json"
    [ "$status" -eq 1 ]
    [[ $output == *'The answers file has no "password"'* ]]
    [ -z "$(calls '^(nix run|nixos-install)')" ]
}

@test "--answers: a configuration that doesn't evaluate stops it, with nothing written" {
    fails nix-core 1
    answers
    unattended --answers "$T/answers.json"
    [ "$status" -eq 1 ]
    [[ $output == *"Aborted: the configuration doesn't evaluate"* ]]
    [ -z "$(calls '^(nix run|nixos-install)')" ]
}

@test "--answers: an install that fails twice stops there" {
    fails nix-build-core 1 1
    answers
    unattended --answers "$T/answers.json"
    [ "$status" -eq 1 ]
    # Once more by itself, as at the terminal (a download that dropped),
    # and then nobody is asked whether to go on trying.
    [ "$(calls '^nix build' | wc -l)" -eq 2 ]
    [ -z "$(calls '^(chpasswd|reboot)')" ]
    # The install window is told it can carry on from here.
    [[ $output == *$'\n@@resumable\n'* ]]
}

@test "--resume with --answers: an install that stopped carries on, with nothing typed or erased" {
    fails nix-build-core 1 1
    answers
    unattended --answers "$T/answers.json"
    [ "$status" -eq 1 ]
    rm "$LOG/calls"
    # Nothing left to answer: the stopped install kept what it needs.
    echo '{}' >"$T/answers.json"
    unattended --resume --answers "$T/answers.json"
    [ "$status" -eq 0 ]
    [[ $output == *"Resuming the install of desk on $D/vda"* ]]
    [[ $output == *"Ready: the new system starts at the next boot."* ]]
    [ "$(calls '^(nix run|nix build|nixos-install|chpasswd|reboot)' | cut -d' ' -f1-2)" = $'nix build\nnixos-install --system\nchpasswd --root' ]
}

@test "--answers: reboot: true restarts at the end" {
    answers '{ "reboot": true }'
    unattended --answers "$T/answers.json"
    [ "$status" -eq 0 ]
    [ "$(calls '^reboot')" = 'reboot ' ]
}

@test "--answers: full: true installs everything now, as before there was a core" {
    answers '{ "full": true }'
    unattended --answers "$T/answers.json"
    [ "$status" -eq 0 ]
    [ "$(calls '^(nix build|nixos-install)' | cut -d' ' -f1-2)" = 'nixos-install --flake' ]
    [[ $output != *"after the first login"* ]]
}

@test "--answers: a file that isn't a JSON object is refused" {
    echo '[1, 2]' >"$T/answers.json"
    unattended --answers "$T/answers.json"
    [ "$status" -eq 1 ]
    [[ $output == *"not a JSON object"* ]]
}

@test "--answers: a dry run keeps the file, and stops before the disk" {
    answers
    FAKE_EUID=1000 TMPDIR=$T unattended --dry-run --answers "$T/answers.json"
    [ "$status" -eq 0 ]
    [[ $output == *"Stopped before touching any disk."* ]]
    [ -e "$T/answers.json" ]
    [ -z "$(calls '^(nix run|nixos-install|chpasswd)')" ]
}

@test "--answers: a dry run that names no disk skips the disk step" {
    answers '{ "disk": null }'
    FAKE_EUID=1000 TMPDIR=$T unattended --dry-run --answers "$T/answers.json"
    [ "$status" -eq 0 ]
    [[ $output == *"The answers name no disk, so the disk step is skipped in this dry run."* ]]
}

@test "--answers: ssh: false is an answer, not a missing one" {
    answers '{ "ssh": false }'
    unattended --answers "$T/answers.json"
    [ "$status" -eq 0 ]
    [[ $output != *"Allow remote access over SSH?"* ]]
}

@test "--answers: ageKey names the key file to try first" {
    cp "$T/age-key.txt" "$T/given key.txt"
    answers "$(jq -n --arg key "$T/given key.txt" '{ ageKey: $key }')"
    FAKE_EUID=1000 TMPDIR=$T unattended --dry-run --answers "$T/answers.json"
    [ "$status" -eq 0 ]
    [[ $output == *"$T/given key.txt"* ]]
}

@test "--answers: an ageKey that isn't there is refused" {
    answers "$(jq -n --arg key "$T/no-such-key.txt" '{ ageKey: $key }')"
    unattended --answers "$T/answers.json"
    [ "$status" -eq 1 ]
    [[ $output == *"--answers: ageKey $T/no-such-key.txt isn't a readable file."* ]]
}

@test "--answers: an answer that isn't accepted stops it: nobody is there to give another" {
    answers '{ "user": { "username": "Not A Login" } }'
    unattended --answers "$T/answers.json"
    [ "$status" -eq 1 ]
    [[ $output == *"The answers file's \"user.username\" wasn't accepted (above), and nobody is here to ask."* ]]
    [ -z "$(calls '^(nix run|nixos-install)')" ]
}

@test "--answers: a question that comes back a second time stops it" {
    # The first asking gets its default; a second one means that wasn't
    # enough, and there's nobody to say anything else.
    sys 'UNATTENDED=1; confirm "Check again?" y && echo first-yes; confirm "Check again?" y; echo not-reached'
    [ "$status" -eq 1 ]
    [[ $output == *"first-yes"* ]]
    [[ $output == *'Stopped at "Check again?": it was asked again, and nobody is here to answer.'* ]]
    [[ $output != *"not-reached"* ]]
}

@test "--answers: partitioning that fails stops it: nobody is there to run it again" {
    fails nix-disko 1
    answers
    unattended --answers "$T/answers.json"
    [ "$status" -eq 1 ]
    [[ $output == *"disko failed;"*"may be partly wiped. Running the install again starts over."* ]]
    [ "$(calls '^nix run' | wc -l)" -eq 1 ]
    [ -z "$(calls '^(nix build|nixos-install)')" ]
}

@test "--answers: with no config on any drive, a new one: the machine named, from the OS's standard settings" {
    rm -r "$T/stick"
    mkdir "$T/stick"
    # The OS as in the Nix store: nothing in it can be written to.
    chmod -R a-w "$OS_DIR"
    answers '{ "source": null, "host": null, "newHost": { "name": "kitchen" },
               "user": { "username": "maria", "name": "Maria Silva", "timeZone": "America/Sao_Paulo", "locale": "pt_BR.UTF-8" } }'
    INSTALLED_USER=maria unattended --answers "$T/answers.json"
    chmod -R u+w "$OS_DIR"
    [ "$status" -eq 0 ]
    [[ $output == *"No config repo on the drives: starting a new one, for a new machine."* ]]
    [[ $output == *"hosts/kitchen: new, starting from SuccubiOS's standard settings."* ]]
    n=$TARGET/home/maria/.succubi-os
    grep -qF "disk = \"$D/disk/by-id/virtio-DISK1\";" "$n/hosts/kitchen/variables.nix"
    [ "$(jq -r .username "$n/hosts/kitchen/user.json")" = maria ]
    [ "$(git -C "$n" log --format=%s)" = 'kitchen, as installed' ]
    [[ $(calls '^nix build') == *'#coreSystems."kitchen"'* ]]
}

@test "--answers: a new config with no name for its machine stops before anything is touched" {
    rm -r "$T/stick"
    mkdir "$T/stick"
    answers '{ "source": null, "host": null }'
    unattended --answers "$T/answers.json"
    [ "$status" -eq 1 ]
    [[ $output == *"Not a valid hostname."* ]]
    [[ $output == *'The answers file'"'"'s "newHost.name" wasn'"'"'t accepted (above), and nobody is here to ask.'* ]]
    [ -z "$(calls '^(nix run|nixos-install)')" ]
}

@test "--answers: a new machine copied from one that isn't in the config stops it" {
    answers '{ "host": null, "newHost": { "name": "kitchen", "from": "nope" } }'
    unattended --answers "$T/answers.json"
    [ "$status" -eq 1 ]
    [[ $output == *'--answers: newHost.from "nope" isn'"'"'t a machine in hosts/ to copy.'* ]]
}

# --- offline ----------------------------------------------------------------

@test "offline on the live stick: the install goes on, from the stick alone" {
    echo 1234 >"$STICK_MARK"
    fails curl 1 1 1 1
    answers
    unattended --answers "$T/answers.json"
    [ "$status" -eq 0 ]
    [[ $output == *"Not online, and no need: this stick holds the system it installs."* ]]
    # Only the core is evaluated: a module outside it may need a download
    # just to be evaluated.
    [[ $output == *"Evaluating the core, the part installed now."* ]]
    [ -z "$(calls 'nixosConfigurations')" ]
    [ "$(calls '^nix eval.*coreSystems' | wc -l)" -eq 1 ]
    # Nor are the flake's inputs downloaded one by one first: they're on
    # the stick, and each try was a warning on the window's last page.
    [ -z "$(calls 'fetchTree')" ]
    [[ $output != *"Downloading the"*"flake inputs"* ]]
    [[ $output != *"couldn't download it now"* ]]
    # Nix isn't left waiting on a cache it can't reach, and still takes
    # what the stick holds: the stick is the one place asked, substitution
    # stays on though `nix` turns it off with no network, and derivations
    # marked as not worth fetching are copied too, not built again (that
    # had an offline install building bash from a source it couldn't get).
    local build
    build=$(calls '^nix build')
    [[ $build == *"--option substituters auto?trusted=1"* ]]
    [[ $build != *"--extra-substituters"* ]]
    [[ $build == *"--option substitute true"* ]]
    [[ $build == *"--option always-allow-substitutes true"* ]]
    # What the evaluation wrote in the live system's store is signed by
    # nobody, and has to reach the new disk all the same.
    [[ $build == *"--option require-sigs false"* ]]
}

@test "offline anywhere else: it stops, with nobody to bring the network up" {
    fails curl 1 1 1 1
    answers
    unattended --answers "$T/answers.json"
    [ "$status" -eq 1 ]
    [[ $output == *"Can't reach cache.nixos.org"* ]]
    [ -z "$(calls '^(nix run|nixos-install)')" ]
}

@test "offline on the live stick with full: true: it stops, since that needs the downloads" {
    echo 1234 >"$STICK_MARK"
    fails curl 1 1 1 1
    answers '{ "full": true }'
    unattended --answers "$T/answers.json"
    [ "$status" -eq 1 ]
    [ -z "$(calls '^(nix run|nixos-install)')" ]
}

@test "offline on the live stick, building elsewhere: it stops, since that isn't a core install" {
    echo 1234 >"$STICK_MARK"
    fails curl 1 1 1 1
    answers '{ "buildElsewhere": true }'
    unattended --answers "$T/answers.json"
    [ "$status" -eq 1 ]
    [[ $output == *"Not online, and this install downloads the whole system (or waits for another machine to send it)"* ]]
    [ -z "$(calls '^(nix run|nixos-install)')" ]
}

@test "offline on the live stick: a core that doesn't evaluate stops it, with the error shown" {
    echo 1234 >"$STICK_MARK"
    fails curl 1 1 1 1
    fails nix-core 1
    answers
    unattended --answers "$T/answers.json"
    [ "$status" -eq 1 ]
    [[ $output == *"It doesn't evaluate. The end of the error (all of it: $W/eval.log):"* ]]
    [[ $output == *"Aborted: the configuration doesn't evaluate"* ]]
    [ -z "$(calls '^(nix run|nix build|nixos-install)')" ]
}

# --- the core install, asked for at the terminal ---------------------------

@test "at the terminal too: a repo with a core installs it first, and --full doesn't" {
    plain=$'\n\n\n\n\n\n\n\nsecret\nsecret\n\nYES\nn\n'
    FAKE_TTY=1 PATH="$STUBS:$PATH" run bash "$INSTALLER" --host desk --disk "$D/vda" --age-key "$T/age-key.txt" "$T/stick" <<<"$plain"
    [ "$status" -eq 0 ]
    [ "$(calls '^(nix build|nixos-install)' | cut -d' ' -f1-2)" = $'nix build\nnixos-install --system' ]
    [[ $output == *"the rest downloads by itself"* ]]

    rm -rf "$LOG/calls" "$TARGET" "$W"
    mkdir -p "$TARGET"
    : >"$T/mounts"
    FAKE_TTY=1 PATH="$STUBS:$PATH" run bash "$INSTALLER" --full --host desk --disk "$D/vda" --age-key "$T/age-key.txt" "$T/stick" <<<"$plain"
    [ "$status" -eq 0 ]
    [ "$(calls '^(nix build|nixos-install)' | cut -d' ' -f1-2)" = 'nixos-install --flake' ]
}

@test "find_deferred: the modules on that aren't in the core" {
    config
    sys 'HOST=desk; load_modules; init_selection; find_deferred; printf "%s" "$DEFERRED"'
    [ "$status" -eq 0 ]
    [[ $output == *"gaming/steam.nix"* ]]
    [[ $output == *"desktop/flatpak.nix"* ]]
    [[ $output != *"system/boot.nix"* ]]
    [[ $output != *"home/apps/zen.nix"* ]]
}

@test "find_deferred: nothing is, with --full or when another machine builds the system" {
    config
    sys 'HOST=desk ELSEWHERE=1; load_modules; init_selection; find_deferred; echo "[$DEFERRED]"'
    [ "$output" = '[]' ]
    sys 'HOST=desk FULL=1; load_modules; init_selection; find_deferred; echo "[$DEFERRED]"'
    [ "$output" = '[]' ]
}

# --- --describe -----------------------------------------------------------

describe_run() {
    PATH="$STUBS:$PATH" run --separate-stderr bash "$INSTALLER" --describe "$@" </dev/null
}

@test "--describe: the machine, the config's machines, the OS's modules, and the disks, as JSON" {
    describe_run "$T/stick"
    [ "$status" -eq 0 ]
    d() { jq -r "$1" <<<"$output"; }
    [ "$(d .source)" = "$T/stick/succubi-os" ]
    [ "$(d '[.uefi, .online, .stick, .coreInstall] | join(" ")')" = 'true true false true' ]
    [ "$(d .ramMib)" = 32768 ]
    [ "$(d '.hardware | [.laptop, .cpu] | join(" ")')" = 'false amd' ]
    [ "$(d '.hosts | map(.name) | join(" ")')" = 'desk lap' ]
    [ "$(d .suggestedHost)" = desk ]
    [ "$(d '.hosts[1] | [.isLaptop, .cpu, .keyboardLayout, .keyboardModel, .username, .timeZone] | join(" ")')" = 'true intel br abnt2 tester Europe/Lisbon' ]
    [ "$(d '.hosts[1].disabledModules | join(" ")')" = 'gaming/vr.nix' ]
    [ "$(d '.modules | map(select(.core)) | map(.key) | join(" ")')" = 'system/disko.nix system/boot.nix system/base.nix home/hyprland.nix home/apps/zen.nix' ]
    [ "$(d '.modules[] | select(.key == "gaming/steam.nix") | .description')" = 'Steam, with Proton.' ]
    [ "$(d '.disks | length')" = 1 ]
    [ "$(d '.disks[0] | [.device, .size, .bytes, .model, .transport, .removable] | join("|")')" = "$D/vda|500G|500000000000|Virtual disk|virtio|false" ]
    [ "$(d '.timeZones | index("Europe/Paris") != null')" = true ]
    [ "$(d '.locales | index("pt_BR.UTF-8") != null')" = true ]
    [ "$(d .needsAgeKey)" = true ]
    [ "$(d .newConfig)" = false ]
    # What a new machine starts from when it's no copy of those.
    [ "$(d '.standard | [.isLaptop, .cpu, .keyboardLayout, .username, .timeZone] | join(" ")')" = 'false amd us user Etc/UTC' ]
    [ "$(d '.standard.disabledModules | join(" ")')" = 'system/secrets.nix network/protonvpn.nix gaming/vr.nix' ]
}

@test "--describe: with no config on the drives: a new one, no machines, and no secrets to have a key for" {
    rm -r "$T/stick"
    mkdir "$T/stick"
    PATH="$STUBS:$PATH" run --separate-stderr bash "$INSTALLER" --describe </dev/null
    [ "$status" -eq 0 ]
    d() { jq -r "$1" <<<"$output"; }
    [ "$(d '[.newConfig, .source, .sourceDetails, .suggestedHost] | join("|")')" = 'true|a new config||' ]
    [ "$(d '.hosts | length')" = 0 ]
    [ "$(d '.standard.username')" = user ]
    [ "$(d '[.needsAgeKey, .ageKeyFrom] | join("|")')" = 'false|' ]
    [ "$(d '.lockedModules | join(" ")')" = 'system/secrets.nix network/protonvpn.nix' ]
}

@test "--describe: a machine with two graphics cards, and where each one is" {
    gpu 0000:00:02.0 0x8086 boot
    gpu 0000:01:00.0 0x10de
    describe_run "$T/stick"
    [ "$status" -eq 0 ]
    [ "$(jq -r '.hardware.gpus | sort | join(" ")' <<<"$output")" = 'intel nvidia' ]
    [ "$(jq -cS '.hardware.gpuBusIds' <<<"$output")" = '{"intel":"PCI:0:2:0","nvidia":"PCI:1:0:0"}' ]
}

@test "--describe: installs nothing, and keeps the JSON apart from what the steps say" {
    describe_run "$T/stick"
    [ "$status" -eq 0 ]
    jq -e . <<<"$output" >/dev/null
    [[ $stderr == *"Looking for a config"* ]]
    [ -z "$(calls '^(nix run|nixos-install|chpasswd|mount )')" ]
}

@test "--describe: without the age key, the modules that need the secrets are the locked ones" {
    describe_run "$T/stick"
    [ "$(jq -r '.ageKeyFrom' <<<"$output")" = '' ]
    [ "$(jq -r '.lockedModules | join(" ")' <<<"$output")" = 'system/secrets.nix network/protonvpn.nix' ]
    cp "$T/age-key.txt" "$T/stick/age-key.txt"
    describe_run "$T/stick"
    [ "$(jq -r '.ageKeyFrom != ""' <<<"$output")" = true ]
    [ "$(jq -r '.lockedModules | length' <<<"$output")" = 0 ]
}

# The stick as the live session has it: its NIXCFG partition mounted, the
# config on it and the age key next to the config's flake.nix
# (prepare-usb.sh).
stick_with_key() {
    cp "$T/age-key.txt" "$T/stick/succubi-os/key.txt"
    disk /dev/sdb disk '' 58G 1 'Flash Disk' usb 1 1 '' '' '' ''
    disk /dev/sdb3 part /dev/sdb 50G 1 '' '' '' '' vfat NIXCFG "$T/stick" ''
}

@test "--describe: a key on the stick is said by where it was found, which is no file's path" {
    # The install window handed this back as --answers' ageKey, and the
    # install stopped: "isn't a readable file". Hence its name, and no
    # ageKey here for anything to hand back.
    stick_with_key
    describe_run
    [ "$status" -eq 0 ]
    [ "$(jq -r '.ageKeyFrom' <<<"$output")" = '/dev/sdb3 "NIXCFG" → /succubi-os/key.txt' ]
    [ "$(jq -r 'has("ageKey")' <<<"$output")" = false ]
    [ "$(jq -r '.lockedModules | length' <<<"$output")" = 0 ]
}

@test "--answers: the key on the stick is found again without being named, as the install window leaves it" {
    stick_with_key
    jq -n --arg disk "$D/vda" '{ host: "desk", disk: $disk, password: "secret", luksPassphrase: "disk-secret" }' >"$T/answers.json"
    unattended --answers "$T/answers.json"
    [ "$status" -eq 0 ]
    [[ $output == *'Found it: /dev/sdb3 "NIXCFG" → /succubi-os/key.txt'* ]]
    [[ $output == *"Age key installed to /var/lib/sops-nix/key.txt."* ]]
    cmp "$TARGET/var/lib/sops-nix/key.txt" <(printf '# public key: %s\n%s\n' "$(age-keygen -y "$T/age-key.txt")" "$(grep '^AGE-SECRET-KEY' "$T/age-key.txt")")
}

@test "--answers: where --describe found the key, handed back as ageKey, is refused as the file it isn't" {
    stick_with_key
    answers '{ "ageKey": "/dev/sdb3 \"NIXCFG\" → /succubi-os/key.txt" }'
    unattended --answers "$T/answers.json"
    [ "$status" -eq 1 ]
    [[ $output == *'--answers: ageKey /dev/sdb3 "NIXCFG" → /succubi-os/key.txt isn'"'"'t a readable file.'* ]]
}

@test "--describe: on the live stick, offline: says so, and still describes" {
    echo 1234 >"$STICK_MARK"
    fails curl 1 1
    describe_run "$T/stick"
    [ "$status" -eq 0 ]
    [ "$(jq -r '[.online, .stick] | join(" ")' <<<"$output")" = 'false true' ]
}

@test "--describe: a machine whose variables.nix doesn't evaluate is left out" {
    echo '# BROKEN' >>"$T/stick/succubi-os/hosts/lap/variables.nix"
    describe_run "$T/stick"
    [ "$status" -eq 0 ]
    [ "$(jq -r '.hosts | map(.name) | join(" ")' <<<"$output")" = desk ]
    [[ $stderr == *"hosts/lap/variables.nix doesn't evaluate: left out."* ]]
}
