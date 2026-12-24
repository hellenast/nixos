#!/usr/bin/env bash
# Fresh SuccubiOS install from the live ISO, as unattended as it can be: every
# question comes first, and after the wipe confirmation the only thing left
# to type is the LUKS passphrase.
#
# What it does, in order:
#   1. Checks the ISO was booted in UEFI mode (boot.nix uses systemd-boot)
#      and is online, offering to join a Wi-Fi network through nmcli if not.
#   2. Looks for a config repo: the folder that says what someone's
#      machines are (a flake.nix with SuccubiOS as its input next to
#      hosts/, up to 4 folders deep), which an installed machine keeps as
#      ~/.succubi-os. On every USB stick (or a VM's disc labelled NIXCFG,
#      from prepare-usb.sh --vm), mounting each filesystem read-only, then
#      on the other drives if the sticks have none. Age private keys get
#      collected on the way. With more than one it asks which, showing each
#      one's last commit or change. The chosen one goes to RAM, so the
#      stick can come out after. With none, which is how most machines are
#      installed, it starts a new one from the OS's templates/config.
#      The OS itself is never what's looked for: it's the copy this script
#      comes with (the flake's `fresh-install` package, which the ISOs
#      have as their command), and every install is built with that one,
#      whatever commit a config repo's flake.lock pins.
#   3. Asks which machine in the config's hosts/ this is, suggesting the
#      one whose hardware matches (laptop or not, CPU, GPUs) — or sets up a
#      new one, starting from a copy of another or from the OS's
#      hosts/example; a new config has no machines, so there it's always a
#      new one. Shows who it would be installed for (user.json: username,
#      name, time zone, language) and asks whether that's right; if not,
#      asks for each, and they become the machine's own
#      hosts/<name>/user.json. Asks whether it's a laptop, and brings the
#      machine's cpu, vendor (a laptop's maker), gpus and NVIDIA PRIME bus
#      IDs in line with what's actually there. Then asks whether the keys
#      in sshAuthorizedKeys may log in to it over SSH: kept for a machine
#      already in hosts/, off by default for a new one; off empties its
#      sshAuthorizedKeys, so it runs no SSH server.
#   4. Switches the ISO's keyboard to the machine's keymap (the laptops'
#      ABNT2), so passwords typed here are the ones it'll expect.
#   5. Checks the age keys against the recipient in the config's
#      secrets/secrets.yaml, if it has one. A match is installed to /var/lib/sops-nix/key.txt before nixos-install,
#      so system/secrets.nix and network/protonvpn.nix work from the first
#      boot. No match: both are left out of this install (docs/installing.md
#      has how to add them back). Someone's own tokens, collected in the
#      stick's personal-secrets/ folder before the old system goes, are
#      picked up here too (step 12).
#   6. Lists every disk and asks which one to install on, then sets the
#      machine's `disk` to its /dev/disk/by-id path.
#   7. Detects the hardware with nixos-generate-config and writes the
#      machine's hardware-configuration.nix: straight away for a new machine
#      or a placeholder, after showing the diff otherwise.
#   8. Asks which modules to install, one group at a time, keeping the
#      dependencies between them consistent (across groups too), and writes
#      the machine's disabledModules.
#   9. Asks for the user's password, and root's (the same, by default).
#  10. Evaluates the whole configuration before touching the disk, so a
#      module combination that doesn't work is caught while nothing is lost.
#  11. After a typed confirmation: disko (asks for the LUKS passphrase), the
#      age key, nixos-install, the passwords. What nixos-install prints is
#      kept on the new disk (/var/log/fresh-install). When it fails, the
#      first error is shown again, with what the kernel reported meanwhile,
#      and it's tried once more without asking (with less built at once, if
#      a build was killed for lack of memory). A boot partition whose
#      filesystem broke on the way is made again and written again.
#      On a machine with little RAM (asked below 6 GB, or
#      --build-elsewhere), nixos-install builds nothing: the script waits
#      there for another machine to build the system and copy it in
#      (installer/build-for.sh), then only puts it in place.
#  12. Copies the collected tokens to ~/.config/sops/incoming, where `secrets init`
#      takes them in after the first login (modules/home/secrets.nix),
#      and the config repo to ~/.succubi-os. One found on a stick keeps its
#      .git, so `git status`/`git diff` there show what this script changed
#      (not a .git that only points at a repo elsewhere, as in a git
#      worktree: that copy is installed without history). A new one becomes
#      a git repo with one commit, the machine as installed. Carries over
#      network connections made in the ISO, makes the new install the
#      next boot, and offers to reboot.
#
# What's installed before the first boot is the machine's core (the desktop
# itself: installer/core-modules.nix), built straight into the new disk.
# From the live stick (installer/live.nix) that's a copy of what
# the stick holds: a few minutes, with no internet. The other modules
# picked come with the machine's first deploy, which starts by itself
# after the first login (installer/first-boot.nix). --full installs all
# of it now instead, as this script always did before.
#
# The live stick's install window asks the same questions in a window:
# --describe prints what there is to choose from, as JSON, and
# --answers FILE runs the install with what was chosen, asking nothing.
#
# Usage: sudo bash fresh-install.sh [--dry-run] [--full] [--host NAME] [--disk DEVICE] [--age-key FILE] [CONFIG]
# (--help explains them). docs/installing.md covers the whole reinstall.

set -euo pipefail
shopt -s nullglob

# Set once, respected by both the `nix` CLI and nixos-install (which
# shells out to `nix build` internally but has its own, more limited,
# arg parser that does NOT understand --extra-experimental-features).
#
# The timeouts: a download that stalls fails (and is retried) after a
# minute, instead of leaving the evaluation or the install waiting on it
# for good with nothing on screen.
export NIX_CONFIG="extra-experimental-features = nix-command flakes
connect-timeout = 20
stalled-download-timeout = 60"

# The same for git, which Nix runs for git inputs (Quickshell, through
# caelestia-shell) and builtins.fetchGit: give up on a connection slower
# than 1 KB/s for a minute, and never wait for credentials — a prompt
# nobody can see would hang it too.
export GIT_TERMINAL_PROMPT=0 GIT_HTTP_LOW_SPEED_LIMIT=1000 GIT_HTTP_LOW_SPEED_TIME=60

# --- Module rules (paths relative to modules/) ---

# Always installed, so not offered in the module picker: without them the
# system doesn't build or boot, or the rest of the config falls apart
# (other modules use options defined in home/caelestia.nix, for one).
REQUIRED_MODULES=(
    system/disko.nix system/boot.nix system/gpu.nix system/base.nix
    system/nix.nix system/settings.nix system/power.nix
    desktop/session.nix desktop/caelestia.nix
    home/caelestia.nix home/hyprland.nix home/terminal.nix
)

# "A needs B": the picker switches B on along with A, and A off along with
# B. Mirrors the notes in modules/default.nix; keep the two in step. A
# config repo's own modules say theirs in its modules/default.nix, as
# "# needs: B" after the module's line (parse_imports).
declare -gA MODULE_NEEDS=(
    [network/protonvpn.nix]="system/secrets.nix"  # reads config.sops.secrets
    [apps/amazfit.nix]="desktop/flatpak.nix"      # a Flatpak app
    [gaming/roblox.nix]="desktop/flatpak.nix"     # a Flatpak app
    [desktop/flatpak-store.nix]="desktop/flatpak.nix" # a store for Flathub
    [gaming/vr.nix]="gaming/steam.nix"            # ALVR streams SteamVR
    [gaming/trainers.nix]="gaming/steam.nix"      # trainers run inside Steam's Proton games
    [desktop/soundpad.nix]="desktop/audio.nix"    # its daemon plays through PipeWire
    [virtualisation/windows-vm.nix]="virtualisation/audio-routing.nix"
    [virtualisation/audio-routing.nix]="virtualisation/windows-vm.nix desktop/audio.nix"
    [network/tor.nix]="home/apps/vesktop.nix"     # its launcher is "Vesktop (Tor)"
)

# Where disko mounts the new system (its default root mountpoint), and
# so where everything is installed.
TARGET=/mnt

# Decrypts secrets/secrets.yaml during activation, so it can only be
# installed with the age key in place.
SECRETS_MODULE=system/secrets.nix

# --- Output and prompts ---

if [[ -t 1 ]]; then
    BOLD=$'\e[1m' DIM=$'\e[2m' RED=$'\e[31m' GREEN=$'\e[32m' YELLOW=$'\e[33m' BLUE=$'\e[34m' RESET=$'\e[0m'
else
    BOLD='' DIM='' RED='' GREEN='' YELLOW='' BLUE='' RESET=''
fi

step() { printf '\n%s==> %s%s\n' "$BOLD$BLUE" "$*" "$RESET"; }
info() { printf '    %s\n' "$*"; }
ok() { printf '    %s%s%s\n' "$GREEN" "$*" "$RESET"; }
warn() { printf '%s!!  %s%s\n' "$YELLOW" "$*" "$RESET" >&2; }
die() {
    printf '%s!!  %s%s\n' "$RED" "$*" "$RESET" >&2
    exit 1
}

# --- Answers given up front (--answers FILE) ---
#
# Nothing is asked then: FILE, a JSON object, has the answers, and a
# question it has none for takes its default. It's what the live stick's
# install window runs (installer/wizard), and an install nobody watches
# can use it too. What it may hold (docs/installing.md has an example):
#
#   source            the config repo to install a machine of, as CONFIG
#                     on the command line
#   host              the machine in hosts/ this is; or, for a new one,
#   newHost           { "name": ..., "from": the machine to copy }; without
#                     "from", it starts from the OS's standard settings
#   user              { "username", "name", "timeZone", "locale" }: who
#                     it's for, when not who the config says. The
#                     language (locale) is only asked for here: see
#                     choose_user
#   laptop            true or false; as detected when left out
#   keyboard          { "layout", "variant", "model", "console" }: the
#                     machine's keyboardLayout, keyboardVariant,
#                     keyboardModel and consoleKeyMap
#   ssh               whether the keys in sshAuthorizedKeys may log in
#   ageKey            the age key's file, as --age-key
#   disk              the disk to erase and install on. Never guessed.
#   smallDisk, failingDisk   true to install on a disk under 64 GB, or
#                     one SMART says is failing
#   modules           the modules to install, of those that can be left
#                     out; as the config has the machine when left out
#   password, rootPassword   root's is the user's when left out
#   luksPassphrase    the disk's passphrase, typed at every boot
#   buildElsewhere, full     as --build-elsewhere and --full
#   reboot            true to reboot at the end
#
# The file holds passwords: keep it readable by root only. It's read once
# and deleted (not in a dry run).
ANSWER_FILE='' UNATTENDED=0
declare -gA GIVEN=()  # the answers, by name ("user.timeZone")
GIVEN_MODULES=''      # `modules`, one a line
GIVEN_HAS_MODULES=0
ANSWER_KEYS=(source host newHost.name newHost.from user.username user.name user.timeZone user.locale laptop
    keyboard.layout keyboard.variant keyboard.model keyboard.console ssh ageKey disk smallDisk failingDisk
    password rootPassword luksPassphrase buildElsewhere full reboot)

load_answers() {
    local key value
    command -v jq >/dev/null || die "--answers needs jq, which this system doesn't have (the SuccubiOS ISOs do)."
    jq -e 'type == "object"' "$ANSWER_FILE" >/dev/null 2>&1 || die "--answers $ANSWER_FILE: not a JSON object."
    for key in "${ANSWER_KEYS[@]}"; do
        # Absent and null are both "no answer"; false is an answer (as
        # text, "false", like the others: jq -e fails on nothing printed).
        if value=$(jq -er --arg key "$key" 'getpath($key | split(".")) | select(. != null) | tostring' "$ANSWER_FILE" 2>/dev/null); then
            GIVEN[$key]=$value
        fi
    done
    if [[ $(jq -r '.modules | type' "$ANSWER_FILE") == array ]]; then
        GIVEN_HAS_MODULES=1
        GIVEN_MODULES=$(jq -r '.modules[] | strings' "$ANSWER_FILE")
    fi
    UNATTENDED=1
    if [[ -n ${GIVEN[source]+x} ]]; then SOURCE_ARG=${GIVEN[source]}; fi
    if [[ -n ${GIVEN[host]+x} ]]; then HOST_ARG=${GIVEN[host]}; fi
    if [[ -n ${GIVEN[disk]+x} ]]; then DISK_ARG=${GIVEN[disk]}; fi
    if [[ -n ${GIVEN[ageKey]+x} ]]; then
        [[ -r ${GIVEN[ageKey]} ]] || die "--answers: ageKey ${GIVEN[ageKey]} isn't a readable file."
        AGE_KEY_ARG=$(realpath "${GIVEN[ageKey]}")
    fi
    if [[ ${GIVEN[ssh]-} == false ]]; then NO_SSH=1; fi
    if [[ ${GIVEN[full]-} == true ]]; then FULL=1; fi
    if [[ ${GIVEN[buildElsewhere]-} == true ]]; then ELSEWHERE=1; fi
    if ((!DRY_RUN)); then rm -f "$ANSWER_FILE"; fi
}

# unattended_answer PROMPT DEFAULT — what an unattended run answers a
# question with: the answers file's entry for it ($Q names which, on the
# questions that have one), or else its default. Asked a second time, the
# question wasn't satisfied with that, and nobody is there to give
# another: the install stops, with the reason in the warning before.
unattended_answer() {
    local key=${Q:-$1} mark
    mark=$WORK/asked/$(printf '%s' "$key" | tr -c 'A-Za-z0-9._-' _)
    if [[ -e $mark ]]; then
        if [[ -n ${Q-} ]]; then die "The answers file's \"$Q\" wasn't accepted (above), and nobody is here to ask."; fi
        die "Stopped at \"$1\": it was asked again, and nobody is here to answer."
    fi
    mkdir -p "$WORK/asked"
    : >"$mark"
    if [[ -n ${Q-} && -n ${GIVEN[$Q]+x} ]]; then printf '%s\n' "${GIVEN[$Q]}"; else printf '%s\n' "$2"; fi
}

# ask PROMPT [DEFAULT] — prints the answer (DEFAULT if empty).
ask() {
    local prompt=$1 default=${2-} reply
    if ((UNATTENDED)); then
        unattended_answer "$prompt" "$default"
        return
    fi
    [[ -z $default ]] || prompt+=" [$default]"
    read -rp "$prompt: " reply || die "No input, aborting."
    printf '%s\n' "${reply:-$default}"
}

# confirm PROMPT [y|n] — a yes/no question; succeeds on yes.
confirm() {
    local prompt=$1 default=${2:-y} reply hint='[Y/n]'
    if ((UNATTENDED)); then
        reply=$(unattended_answer "$prompt" "$default")
        [[ $reply == y || $reply == true ]]
        return
    fi
    [[ $default == y ]] || hint='[y/N]'
    while true; do
        read -rp "$prompt $hint " reply || die "No input, aborting."
        case ${reply:-$default} in
            [Yy] | [Yy][Ee][Ss]) return 0 ;;
            [Nn] | [Nn][Oo]) return 1 ;;
        esac
    done
}

# choose COUNT [DEFAULT] — prints a number from 1 to COUNT.
choose() {
    local count=$1 default=${2-} reply
    while true; do
        # (A command substitution doesn't stop the script when what's in
        # it dies: with no input left, this would ask forever.)
        reply=$(ask "Choice (1-$count)" "$default") || exit 1
        if [[ $reply =~ ^[0-9]+$ ]] && ((10#$reply >= 1 && 10#$reply <= count)); then
            printf '%s\n' "$((10#$reply))"
            return 0
        fi
        warn "Enter a number from 1 to $count."
    done
}

# new_password PROMPT — asks twice, prints the yescrypt hash.
new_password() {
    local first second
    if ((UNATTENDED)); then
        first=${GIVEN[${Q-}]-}
        [[ -n $first ]] || die "The answers file has no \"${Q-password}\" ($1), and nobody is here to ask."
        printf '%s\n' "$first" | mkpasswd -m yescrypt -s
        return
    fi
    while true; do
        read -rsp "$1: " first || die "No input, aborting."
        printf '\n' >&2
        if [[ -z $first ]]; then
            warn "It can't be empty."
            continue
        fi
        read -rsp "Again: " second || die "No input, aborting."
        printf '\n' >&2
        if [[ $first == "$second" ]]; then break; fi
        warn "They don't match."
    done
    printf '%s\n' "$first" | mkpasswd -m yescrypt -s
}

# --- Progress for long steps ---

# Bytes received on every network interface but loopback, so far.
rx_bytes() {
    awk 'NR > 2 {
        name = $0; sub(/:.*/, "", name); gsub(/ /, "", name)
        line = $0; sub(/^[^:]*:/, "", line); split(line, field, " ")
        if (name != "lo") total += field[1]
    } END { print total + 0 }' /proc/net/dev 2>/dev/null || echo 0
}

# Memory still available (MemAvailable), in MiB.
free_mib() { awk '/^MemAvailable:/ { print int($2 / 1024) }' /proc/meminfo 2>/dev/null || echo 0; }

# 75 -> "1m15s".
duration() { if (($1 >= 60)); then printf '%dm%02ds' $(($1 / 60)) $(($1 % 60)); else printf '%ds' "$1"; fi; }

# with_progress LABEL LOG COMMAND... — runs COMMAND (its output going to
# LOG) under a status line updated every second: time so far, what's been
# downloaded meanwhile, and the CPU time the command has used. There's no
# way to know how long nix will take, but numbers that keep moving show
# it isn't stuck. Returns COMMAND's status; ELAPSED is how long it took.
ELAPSED=0
with_progress() {
    local label=$1 log=$2 pid start rx_start cpu free status=0 tick
    tick=$(getconf CLK_TCK 2>/dev/null) || tick=100
    shift 2
    "$@" >"$log" 2>&1 &
    pid=$!
    start=$SECONDS rx_start=$(rx_bytes)
    while kill -0 "$pid" 2>/dev/null; do
        if [[ -t 1 ]]; then
            # utime + stime, fields 14 and 15 of /proc/PID/stat, in ticks.
            cpu=$(awk -v tick="$tick" '{ print int(($14 + $15) / tick) }' "/proc/$pid/stat" 2>/dev/null) || cpu=0
            free=$(free_mib)
            printf '\r\e[K    %s %s · %d MiB downloaded · %s of CPU · %s MiB RAM free%s' "$label" \
                "$(duration $((SECONDS - start)))" $((($(rx_bytes) - rx_start) / 1048576)) "$(duration "${cpu:-0}")" \
                "$free" "$( ((free < 300)) && printf ' — nearly out of memory!')"
        fi
        sleep 1
    done
    wait "$pid" || status=$?
    ELAPSED=$((SECONDS - start))
    if [[ -t 1 ]]; then printf '\r\e[K'; fi
    return "$status"
}

# Downloads the flake's inputs one by one, with a count, before the
# evaluation: on a fresh ISO that's most of its wait, and inside `nix eval`
# it happens silently. Each lands in the store where the evaluation looks
# first (same locked revision and hash), so nothing is downloaded twice.
# Transitive inputs are left to the evaluation, which fetches only the ones
# it uses. A failure here isn't fatal: the evaluation tries again.
#
# Not when offline, which only an install from the live stick gets this
# far: the stick holds every input, the evaluation finds them there, and
# trying each one first was a wait and a warning apiece for nothing.
fetch_inputs() {
    local lock=$CONFIG_DIR/flake.lock expr names name i=0 count
    [[ -f $lock ]] || return 0
    ((ONLINE)) || return 0
    # The OS's inputs: the lock is a config repo's, where the OS is the
    # one input and everything else is below it (build_lock).
    expr="let lock = builtins.fromJSON (builtins.readFile $lock); root = (lock.nodes.succubi-os or lock.nodes.\${lock.root}).inputs; in"
    # Direct inputs only (a list instead of a node name is a `follows`).
    names=$(nix eval --impure --raw --expr "$expr toString (builtins.filter (name: builtins.isString root.\${name}) (builtins.attrNames root))" 2>/dev/null) || return 0
    count=$(wc -w <<<"$names")
    info "Downloading the $count flake inputs (the ones already here take no time):"
    for name in $names; do
        i=$((i + 1))
        # `dir` (a flake in a subfolder) is the flake's business, not the fetcher's.
        if with_progress "[$i/$count] $name" "$WORK/fetch.log" \
            nix eval --impure --raw --expr "$expr (builtins.fetchTree (removeAttrs lock.nodes.\${root.\"$name\"}.locked [ \"dir\" ])).outPath"; then
            info "[$i/$count] $name ($(duration "$ELAPSED"))"
        else
            warn "[$i/$count] $name: couldn't download it now; the evaluation tries again."
        fi
    done
}

# --- Block devices ---

# lsblk rows as fields separated by SEP, in the order of the -o columns.
# lsblk -P hex-escapes anything unsafe in a value (a space becomes \x20),
# so SEP never shows up inside one. (lsblk -r can't be split reliably: an
# empty field there is just two spaces in a row.)
SEP=$'\x1f'
lsblk_rows() {
    local line rest row re='^ *[A-Z0-9_:%-]+="([^"]*)"(.*)$'
    lsblk -Pp "$@" | while IFS= read -r line; do
        row='' rest=$line
        while [[ $rest =~ $re ]]; do
            row+=${BASH_REMATCH[1]}$SEP
            rest=${BASH_REMATCH[2]}
        done
        printf '%s\n' "${row%"$SEP"}"
    done
}

# Undoes lsblk/findmnt's \xNN escapes, for display.
unescape() { printf '%b' "$1"; }

# Mount points (or [SWAP]) of a disk and everything on it, space-separated.
disk_mounts() {
    local mounts
    mounts=$(lsblk -nrpo MOUNTPOINT "$1" 2>/dev/null) || true
    unescape "$(tr -s '\n' ' ' <<<"$mounts" | sed 's/^ *//; s/ *$//')"
}

# "nvme0n1p1 512M vfat · nvme0n1p2 931G crypto_LUKS" for what's on a disk.
disk_contents() {
    local disk=$1 name size fstype label out=''
    while IFS=$SEP read -r -u 3 name size fstype label; do
        if [[ $name == "$disk" && -z $fstype ]]; then continue; fi
        label=$(unescape "$label")
        out+="${out:+ · }${name#/dev/} $size${fstype:+ $fstype}${label:+ \"$label\"}"
    done 3< <(lsblk_rows -n -o NAME,SIZE,FSTYPE,LABEL "$disk")
    printf '%s\n' "${out:-no partitions}"
}

# The most stable path for a whole disk: a /dev/disk/by-id link, preferring
# the model_serial kind over WWN/EUI ones and the shortest name (which skips
# NVMe's "..._1" namespace duplicate). Falls back to by-path, then to the
# kernel name (e.g. an unserialised virtual disk).
disk_id() {
    local disk=$1 link name rank best='' best_rank=99999
    for link in /dev/disk/by-id/*; do
        name=${link##*/}
        if [[ $name =~ -part[0-9]+$ || $(readlink -f "$link") != "$disk" ]]; then continue; fi
        case $name in
            wwn-* | nvme-eui.* | nvme-nvme.*) rank=$((10000 + ${#name})) ;;
            *) rank=${#name} ;;
        esac
        if ((rank < best_rank)); then best=$link best_rank=$rank; fi
    done
    if [[ -z $best ]]; then
        for link in /dev/disk/by-path/*; do
            if [[ ! $link =~ -part[0-9]+$ && $(readlink -f "$link") == "$disk" ]]; then
                best=$link
                break
            fi
        done
    fi
    printf '%s\n' "${best:-$disk}"
}

# "passed", "FAILED", or nothing when SMART can't tell (USB bridges, VMs).
disk_health() {
    local out
    if ((EUID != 0)) || ! command -v smartctl >/dev/null; then return 0; fi
    out=$(smartctl -H "$1" 2>/dev/null) || true
    if grep -qE 'PASSED|Health Status: OK' <<<"$out"; then
        echo passed
    elif grep -q 'FAILED' <<<"$out"; then
        echo FAILED
    fi
}

# --- Setup and preflight ---

DRY_RUN=0 RESUME=0 ELSEWHERE=0 NO_SSH=0 FULL=0 DESCRIBE=0 HOST_ARG='' DISK_ARG='' AGE_KEY_ARG='' SOURCE_ARG=''

usage() {
    cat <<'EOF'
Usage: sudo bash fresh-install.sh [options] [CONFIG]

Installs SuccubiOS onto a disk of your choice, from the live ISO. It asks
everything up front; nothing is written to any disk until you type YES.

CONFIG    a config repo to install a machine of (the folder an installed
          machine keeps as ~/.succubi-os): a directory (or a folder holding
          it), or a git URL to clone. Default: search USB sticks, then
          other drives, and start a new one when there is none.

Options:
  --host NAME       install hosts/NAME instead of asking which machine this is
                    (in a new config, which has none: the new machine's name)
  --disk DEVICE     install on DEVICE (e.g. /dev/nvme0n1) instead of asking
  --age-key FILE    use this age private key instead of searching for one
  --no-ssh          no remote access: nothing logs in to the machine over SSH
                    (its sshAuthorizedKeys emptied), instead of asking
  --resume          carry on with an install that stopped after the disk was
                    set up (nixos-install failed or was interrupted), in the
                    same live session: no questions, no wipe
  --full            install the whole machine before the first boot, downloading
                    all of it now. Without it, only the core goes on the disk
                    (the desktop itself: installer/core-modules.nix), and the
                    rest is downloaded after the first login.
  --answers FILE    ask nothing: FILE, a JSON object, has the answers (the
                    top of the "Answers given up front" part of this script
                    lists them). What the live stick's install window runs.
  --describe        install nothing: print what an install would be choosing
                    from (the config's machines, the OS's modules, this
                    machine's hardware and disks) as JSON, for that window
  --build-elsewhere have another machine build the system and send it over
                    (installer/build-for.sh there), instead of building it
                    here. For a machine with little RAM; asked by itself
                    below 6 GB.
  --dry-run         ask and check everything, evaluate the configuration,
                    then stop before touching any disk. Works without root,
                    but then only already-mounted drives get searched.
  -h, --help        show this help

docs/installing.md covers the whole reinstall, before and after this script.
EOF
}

parse_args() {
    while (($#)); do
        case $1 in
            --dry-run) DRY_RUN=1 ;;
            --resume) RESUME=1 ;;
            --build-elsewhere) ELSEWHERE=1 ;;
            --no-ssh) NO_SSH=1 ;;
            --full) FULL=1 ;;
            --describe) DESCRIBE=1 ;;
            --answers)
                ANSWER_FILE=${2-}
                [[ -r $ANSWER_FILE ]] || die "--answers needs a readable file."
                ANSWER_FILE=$(realpath "$ANSWER_FILE")
                shift
                ;;
            --host)
                HOST_ARG=${2-}
                [[ -n $HOST_ARG ]] || die "--host needs a machine name (a folder in hosts/)."
                shift
                ;;
            --disk)
                DISK_ARG=${2-}
                [[ -n $DISK_ARG ]] || die "--disk needs a device."
                shift
                ;;
            --age-key)
                AGE_KEY_ARG=${2-}
                [[ -r $AGE_KEY_ARG ]] || die "--age-key needs a readable file."
                AGE_KEY_ARG=$(realpath "$AGE_KEY_ARG")
                shift
                ;;
            -h | --help)
                usage
                exit 0
                ;;
            -*) die "Unknown option $1 (see --help)." ;;
            *)
                [[ -z $SOURCE_ARG ]] || die "Only one CONFIG, please (see --help)."
                SOURCE_ARG=$1
                # Relative to where it was started; it works from / below.
                if [[ -e $SOURCE_ARG ]]; then SOURCE_ARG=$(realpath "$SOURCE_ARG"); fi
                ;;
        esac
        shift
    done
    if [[ -n $ANSWER_FILE ]]; then load_answers; fi
    # Describing asks nothing either: every question takes its default.
    if ((DESCRIBE)); then UNATTENDED=1; fi
    cd /
}

setup() {
    if ((EUID == 0)); then
        # RAM: the ISO's root filesystem is a tmpfs.
        WORK=/root/fresh-install
        SCAN_ROOT=/run/fresh-install
    elif ((DRY_RUN || DESCRIBE)); then
        WORK=$(mktemp -d "${TMPDIR:-/tmp}/fresh-install.XXXXXX")
        SCAN_ROOT=''
        warn "Not root: only drives that are already mounted get searched, and SMART isn't checked."
    else
        die "Run it as root: sudo bash fresh-install.sh (or try it out with --dry-run)."
    fi
    # Its answers come from the keyboard; piped in (curl | bash), the
    # prompts would read the script itself.
    if ((!DRY_RUN && !UNATTENDED)) && [[ ! -t 0 ]]; then die "Run it from a terminal: it has questions to ask."; fi
    SRC_COPY=$WORK/repo     # the config repo chosen, whole (becomes ~/.succubi-os)
    CONFIG_DIR=$WORK/config # the copy of it that's patched and built, without .git
    mkdir -p "$WORK"
    rm -rf "$WORK/asked"
    trap unmount_scans EXIT
    trap 'exit 130' INT TERM
}

# The live ISO keeps everything in RAM — its root filesystem, every
# download, the store — and has no swap. Evaluating the configuration takes
# about 2 GB on top. Short on memory, Linux doesn't kill anything: it keeps
# dropping and re-reading program code from the stick, and the install
# crawls for hours with nothing on screen. Below 8 GB of RAM, compressed
# swap in RAM (zram) gives it room: what fills it is mostly source code,
# which compresses several times over. Live system only; no disk is touched.
check_memory() {
    local total_mib device
    total_mib=$(awk '/^MemTotal:/ { print int($2 / 1024) }' /proc/meminfo)
    info "RAM: $((total_mib / 1024)) GB, $(free_mib) MiB free."
    # (Not in a dry run, which changes nothing, and needs root anyway.)
    if ((total_mib >= 8192 || EUID != 0 || DRY_RUN)); then return 0; fi
    if awk 'NR > 1 { found = 1 } END { exit !found }' /proc/swaps; then return 0; fi
    if modprobe zram 2>/dev/null && device=$(zramctl --find --size "${total_mib}M" --algorithm zstd 2>/dev/null) &&
        mkswap "$device" >/dev/null && swapon --priority 100 "$device"; then
        ok "Added ${total_mib} MiB of compressed swap in RAM ($device), so the install doesn't run out of memory."
    else
        warn "Couldn't add swap, and with $((total_mib / 1024)) GB of RAM the evaluation and install may crawl. If it seems stuck, watch the free RAM on its status line."
    fi
    if ((total_mib < 4096)); then
        warn "Under 4 GB of RAM: installing this configuration from the live ISO may still be very slow."
    fi
}

# Building the system here means evaluating it and compiling a few packages
# (the caelestia shell, quickshell, Millennium) inside the live ISO, whose
# own files are in RAM too. With 4 GB that froze the machine for good, twice.
# Another machine can do it instead: this one sets up the disk and waits,
# installer/build-for.sh over there builds the system from this one's
# patched config and copies it into the new disk's store, and nixos-install
# here only has to put it in place.
choose_builder() {
    local total_mib
    ((!ELSEWHERE && !DRY_RUN)) || return 0
    # Unattended, only when the answers say so (load_answers); and from
    # the live stick nothing is compiled here in the first place.
    if ((UNATTENDED)) || from_stick; then return 0; fi
    total_mib=$(awk '/^MemTotal:/ { print int($2 / 1024) }' /proc/meminfo)
    ((total_mib < 6144)) || return 0
    step "Where the system gets built"
    warn "This machine has $((total_mib / 1024)) GB of RAM: building its system here can take many hours, or freeze it."
    info "Another machine with Nix can build it and send it over the network"
    info "(a command to run there, which this install shows when it's time)."
    if confirm "Have another machine build it?" y; then ELSEWHERE=1; fi
}

# This machine's address on the network, for the other one to reach it.
own_address() { ip -4 -o addr show scope global 2>/dev/null | awk '{ sub(/\/.*/, "", $4); print $4; exit }'; }

# Waits for the other machine: build-for.sh writes the system's store path
# to $WORK/system once all of it is in the new disk's store. Sets SYSTEM.
# Already there when an install is resumed.
SYSTEM=''
wait_for_system() {
    local file=$WORK/system address waited=0
    system_arrived() {
        [[ -s $file ]] && SYSTEM=$(<"$file") && [[ $SYSTEM == /nix/store/* && -f $TARGET$SYSTEM/nixos-version ]]
    }
    if system_arrived; then return 0; fi
    address=$(own_address)
    info "The disk is ready. Now, on the machine that builds:"
    info "  ${BOLD}nix run github:hellenast/succubi-os#build-for -- ${address:-THIS-ADDRESS}${RESET}"
    info "It logs in here as nixos: give that user a password first, on another"
    info "console (Alt+F2, then: passwd). Ctrl+C stops the wait; --resume comes back to it."
    until system_arrived; do
        if [[ -t 1 ]]; then printf '\r\e[K    waiting for the system %s' "$(duration "$waited")"; fi
        sleep 2
        waited=$((waited + 2))
    done
    if [[ -t 1 ]]; then printf '\r\e[K'; fi
    ok "The system arrived: $SYSTEM"
}

check_uefi() {
    [[ -d /sys/firmware/efi ]] || die "The ISO was booted in legacy BIOS mode, but this config boots with systemd-boot, which needs UEFI. Boot the stick again through its \"UEFI:\" entry in the firmware's boot menu."
}

online() { curl -sf --max-time 10 -o /dev/null https://cache.nixos.org/nix-cache-info; }

# The live stick (installer/live.nix says so in this file) holds every
# machine's core system and what the rest of an install is built with, so
# a core install from it downloads nothing.
STICK_MARK=${STICK_MARK:-/etc/succubios/offline-install}
# The OS this installer comes with, and the flake.lock a config repo has
# with that very copy as its OS: the `fresh-install` command says where
# both are (flake.nix's package of that name, which an ISO is built with).
STICK_REPO=${STICK_REPO-}
STICK_LOCK=${STICK_LOCK-}
ONLINE=1

# The OS being installed: its modules, the template of a config repo, the
# machine a new one starts from, the partitioning tool. The folder this
# script is in when that's a copy of the OS (a checkout, for trying things
# out), else the one it was packaged with. OS_FLAKE is the same as Nix
# takes it.
OS_DIR=${OS_DIR-}
OS_FLAKE=''

is_os() { [[ -f $1/flake.nix && -f $1/modules/default.nix && -f $1/templates/config/flake.nix && -f $1/hosts/example/variables.nix ]]; }

find_os() {
    local here
    if [[ -z $OS_DIR ]]; then
        here=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
        if is_os "$here"; then OS_DIR=$here; else OS_DIR=$STICK_REPO; fi
    fi
    if [[ -z $OS_DIR ]] || ! is_os "$OS_DIR"; then
        die "No copy of SuccubiOS to install (looked in ${OS_DIR:-no folder}). Run \`fresh-install\` on the SuccubiOS installer ISO; on another NixOS installer: sudo nix --extra-experimental-features 'nix-command flakes' run github:hellenast/succubi-os#fresh-install"
    fi
    # Where it really is (the ISO's is a link into the store): Nix then
    # reads it in place instead of copying it at every call.
    OS_DIR=$(realpath "$OS_DIR")
    OS_FLAKE=path:$OS_DIR
}

# A core install: only the core modules now (installer/core-modules.nix),
# the rest of the machine with its first deploy. Not with --full, and not
# when another machine builds the system (it builds all of it).
core_install() { ((!FULL && !ELSEWHERE)); }

# A core install from the live stick: the one that needs no internet.
from_stick() { [[ -e $STICK_MARK ]] && core_install; }

check_network() {
    step "Network"
    while ! online; do
        if ((!FULL)) && [[ -e $STICK_MARK ]]; then
            ONLINE=0
            ok "Not online, and no need: this stick holds the system it installs."
            info "The rest of the machine is downloaded after the first boot, once it's online."
            return 0
        fi
        if ((UNATTENDED)); then die "Can't reach cache.nixos.org, and the install downloads nearly everything from it."; fi
        warn "Can't reach cache.nixos.org, and the install downloads nearly everything from it."
        if command -v nmcli >/dev/null; then
            if confirm "Connect to a Wi-Fi network?" y; then
                connect_wifi
                continue
            fi
        else
            info "Plug in Ethernet, or set up Wi-Fi from another console (wpa_cli, see the NixOS manual)."
        fi
        confirm "Check again?" y || die "Aborted: no network."
    done
    ok "Online."
}

connect_wifi() {
    local ssid
    nmcli radio wifi on 2>/dev/null || true
    nmcli -f IN-USE,SSID,SIGNAL,SECURITY device wifi list --rescan yes 2>/dev/null | sed 's/^/    /' || true
    ssid=$(ask "Network name (SSID)")
    [[ -n $ssid ]] || return 0
    # --ask: nmcli prompts for the password itself, if the network has one.
    nmcli --ask device wifi connect "$ssid" || warn "Couldn't connect to $ssid."
}

# --- Finding the config repo and the age key ---

CANDIDATES=()    # "dir<SEP>where": config repos found
OLD_COPIES=()    # where: copies of the OS from when machines lived inside it
KEY_FILES=()     # "file<SEP>where": files holding an age private key
PERSONAL_DIRS=() # personal-secrets/ folders (find_personal_secrets)
SCAN_MOUNTS=() # mount points this script created
MOUNTED_AT=''

# Mounts a filesystem read-only under SCAN_ROOT; sets MOUNTED_AT.
mount_readonly() {
    local dev=$1 fstype=$2 options=ro
    # A read-only ext3/4 mount still replays a dirty journal, which writes.
    if [[ $fstype == ext[34] ]]; then options+=,noload; fi
    MOUNTED_AT=$SCAN_ROOT/${dev##*/}
    mkdir -p "$MOUNTED_AT"
    if mount -o "$options" "$dev" "$MOUNTED_AT" 2>/dev/null || mount_through_disk "$dev" "$options"; then
        SCAN_MOUNTS+=("$MOUNTED_AT")
        return 0
    fi
    rmdir "$MOUNTED_AT" 2>/dev/null || true
    return 1
}

# A partition on the stick the ISO booted from (the config partition next
# to the ISO): the ISO's filesystem holds that stick's whole disk, so the
# kernel won't open any partition of it ("Can't open blockdev"). A loop
# device over the whole disk, at the partition's offset, reads it anyway.
mount_through_disk() {
    local dev=$1 options=$2 name start size disk
    name=${dev##*/}
    start=$(cat "/sys/class/block/$name/start" 2>/dev/null) || return 1
    size=$(cat "/sys/class/block/$name/size" 2>/dev/null) || return 1
    disk=$(basename "$(readlink -f "/sys/class/block/$name/..")")
    [[ -b /dev/$disk && $disk != "$name" ]] || return 1
    # sysfs counts in 512-byte sectors, whatever the disk's own sector size.
    mount -o "$options,loop,offset=$((start * 512)),sizelimit=$((size * 512))" "/dev/$disk" "$MOUNTED_AT" 2>/dev/null
}

unmount_scans() {
    local mountpoint
    for mountpoint in "${SCAN_MOUNTS[@]}"; do
        umount "$mountpoint" 2>/dev/null || umount -l "$mountpoint" 2>/dev/null || true
        rmdir "$mountpoint" 2>/dev/null || true
    done
    SCAN_MOUNTS=()
}

add_candidate() {
    local dir candidate
    dir=$(realpath "$1")
    for candidate in "${CANDIDATES[@]}"; do
        if [[ ${candidate%%"$SEP"*} == "$dir" ]]; then return 0; fi
    done
    CANDIDATES+=("$dir$SEP$2")
}

# located PATH DIR WHERE — how to show PATH: on a scanned filesystem
# (WHERE names it, DIR is its mount point) as "WHERE → /path/on/it",
# otherwise as is.
located() {
    local rel=${1#"$2"}
    if [[ -n $3 ]]; then printf '%s → %s\n' "$3" "${rel:-/}"; else printf '%s\n' "$1"; fi
}

# key_text FILE — FILE as plain text, also when it was saved as UTF-16 or
# with a byte order mark (`age-keygen > key.txt` in Windows PowerShell).
key_text() {
    tr -d '\0\377\376\357\273\277' <"$1"
}

# is_config DIR — DIR is a config repo: a flake with SuccubiOS as an input
# and machines in hosts/. Not the OS itself, which mentions its own name
# and has a hosts/ too (it has this script).
is_config() {
    [[ -f $1/flake.nix && -d $1/hosts && ! -f $1/fresh-install.sh ]] && grep -q 'succubi-os' "$1/flake.nix" 2>/dev/null
}

# search_dir DIR [WHERE] — records the config repos, the age keys and the
# personal-secrets/ folders under DIR.
search_dir() {
    local dir=$1 where=${2-} file repo
    # Not what was thrown away: Windows' Recycle Bin on a drive (and the
    # folder it keeps restore points in), a desktop's trash on a stick.
    local prune=(\( -name .git -o -name node_modules -o -path '*/nix/store'
        -o -iname '$RECYCLE.BIN' -o -iname RECYCLER -o -name 'System Volume Information'
        -o -name '.Trash-*' -o -name .Trashes \) -prune -o)
    while IFS= read -r -d '' file; do
        repo=${file%/flake.nix}
        if is_config "$repo"; then
            add_candidate "$repo" "$(located "$repo" "$dir" "$where")"
        elif [[ -f $repo/fresh-install.sh && -f $repo/modules/default.nix && -d $repo/hosts ]]; then
            # The OS with machines in its own hosts/, as it was installed
            # from before: said, not used (find_repo).
            OLD_COPIES+=("$(located "$repo" "$dir" "$where")")
        fi
    done < <(find "$dir" -maxdepth 4 "${prune[@]}" -name flake.nix -type f -print0 2>/dev/null)
    while IFS= read -r -d '' file; do
        PERSONAL_DIRS+=("$file")
    done < <(find "$dir" -maxdepth 4 "${prune[@]}" -name personal-secrets -type d -print0 2>/dev/null)
    while IFS= read -r -d '' file; do
        if grep -qE '^AGE-SECRET-KEY-(PQ-)?1' <(key_text "$file" 2>/dev/null) 2>/dev/null; then
            KEY_FILES+=("$file$SEP$(located "$file" "$dir" "$where")")
        fi
    done < <(find "$dir" -maxdepth 5 "${prune[@]}" -type f -size -32k \( -iname '*key*' -o -iname '*.age' -o -iname '*.txt' \) -print0 2>/dev/null)
}

# scan_devices usb|other — searches every filesystem on USB/removable
# drives, or on all the others.
scan_devices() {
    local want=$1 dev fstype tran hotplug rm label mountpoint removable where disk
    while IFS=$SEP read -r -u 3 dev fstype tran hotplug rm label mountpoint; do
        # Discs only when labelled NIXCFG: the one prepare-usb.sh --vm (or
        # prepare-usb.ps1 -VM) makes for a virtual machine, next to the
        # installer's own.
        if [[ $fstype == iso9660 || $fstype == udf || ${dev##*/} == sr* ]] && [[ $(unescape "$label") != NIXCFG ]]; then continue; fi
        case $fstype in
            '' | swap | crypto_LUKS | LVM2_member | linux_raid_member | zfs_member | squashfs | BitLocker) continue ;;
        esac
        case ${dev##*/} in zram* | loop* | ram*) continue ;; esac
        # Only whole disks report their transport reliably; a partition
        # (or a LUKS/LVM volume on one) takes its disk's.
        disk=$(lsblk -nsrpo NAME,TYPE "$dev" 2>/dev/null | awk '$2 == "disk" { print $1; exit }') || disk=''
        if [[ -n $disk && $disk != "$dev" ]]; then
            read -r hotplug rm tran < <(lsblk -dnro HOTPLUG,RM,TRAN "$disk" 2>/dev/null) || true
        fi
        removable=0
        if [[ $tran == usb || $hotplug == 1 || $rm == 1 ]]; then removable=1; fi
        if [[ $want == usb && $removable == 0 ]] || [[ $want == other && $removable == 1 ]]; then continue; fi
        label=$(unescape "$label") mountpoint=$(unescape "$mountpoint")
        where="$dev${label:+ \"$label\"}"
        if [[ -n $mountpoint ]]; then
            # Already mounted. On internal drives, only where people mount
            # things by hand, not the running system's own filesystems.
            if [[ $removable == 0 && ! $mountpoint =~ ^(/mnt|/media|/run/media)(/|$) ]]; then continue; fi
            info "Searching $where (mounted at $mountpoint)"
            search_dir "$mountpoint" "$where"
        elif ((EUID == 0)); then
            if mount_readonly "$dev" "$fstype"; then
                info "Searching $where ($fstype)"
                search_dir "$MOUNTED_AT" "$where"
            else
                info "Skipped $where: couldn't mount its $fstype filesystem."
            fi
        fi
    done 3< <(lsblk_rows -n -o NAME,FSTYPE,TRAN,HOTPLUG,RM,LABEL,MOUNTPOINT)
}

# git, from the ISO if it has one, else fetched for the occasion (which
# needs the internet).
run_git() {
    if command -v git >/dev/null; then
        git "$@"
    else
        nix run nixpkgs#git -- "$@"
    fi
}

clone_repo() {
    local url=$1 dest=$WORK/clone
    rm -rf "$dest"
    info "Cloning $url"
    run_git clone --quiet "$url" "$dest" || die "Couldn't clone $url."
    search_dir "$dest" "$url"
}

# Unix time of a copy's last commit, or else of its newest .nix file.
repo_timestamp() {
    local dir=$1 time=''
    if [[ -e $dir/.git ]] && command -v git >/dev/null; then
        time=$(git -c safe.directory='*' -C "$dir" log -1 --format=%ct 2>/dev/null) || time=''
    fi
    if [[ -z $time ]]; then
        time=$(find "$dir" -name .git -prune -o -type f -name '*.nix' -printf '%T@\n' 2>/dev/null | sort -n | tail -n 1) || true
        time=${time%.*}
    fi
    printf '%s\n' "${time:-0}"
}

# One line about a copy: its machines, and its last commit or change.
describe_repo() {
    local dir=$1 machines='' last='' changes
    machines=$(list_hosts "$dir" | paste -sd, - | sed 's/,/, /g')
    if [[ -e $dir/.git ]] && command -v git >/dev/null; then
        last=$(git -c safe.directory='*' -C "$dir" log -1 --format='commit %h (%cr): %s' 2>/dev/null) || last=''
        changes=$(git -c safe.directory='*' -C "$dir" status --porcelain --untracked-files=no 2>/dev/null) || changes=''
        if [[ -n $last && -n $changes ]]; then last+=', plus uncommitted changes'; fi
    fi
    if [[ -z $last ]]; then
        last="no git history, last changed $(date -d "@$(repo_timestamp "$dir")" '+%Y-%m-%d %H:%M')"
    fi
    printf 'machines: %s; %s\n' "${machines:-none}" "$last"
}

find_repo() {
    step "Looking for a config"
    local i dir time best=1 best_time=-1 choice=1 where
    SOURCE_DIR='' SOURCE_DESC='' SOURCE_DISK=''
    if [[ -n $SOURCE_ARG ]]; then
        if [[ $SOURCE_ARG =~ ^(https?|ssh|git):// || $SOURCE_ARG =~ ^[^/]+@[^/]+: ]]; then
            clone_repo "$SOURCE_ARG"
        else
            [[ -d $SOURCE_ARG ]] || die "$SOURCE_ARG isn't a directory."
            search_dir "$SOURCE_ARG"
        fi
        if ((${#CANDIDATES[@]} == 0)); then
            die "No config repo in $SOURCE_ARG (a flake.nix with succubi-os as its input, next to hosts/, at most 4 folders deep). Without one, leave it out: the install starts a new config."
        fi
    else
        scan_devices usb
        if ((${#CANDIDATES[@]} == 0)); then
            info "None on USB sticks; trying the other drives."
            scan_devices other
        fi
    fi
    for where in "${OLD_COPIES[@]}"; do
        info "Not used: $where is SuccubiOS as it was when machines lived inside it."
        info "docs/migrating.md there or on GitHub says how to move its machines to a config repo."
    done
    if ((${#CANDIDATES[@]} == 0)); then
        NEW_CONFIG=1
        SOURCE_DESC='a new config'
        ok "No config repo on the drives: starting a new one, for a new machine."
        return 0
    fi

    if ((${#CANDIDATES[@]} > 1)); then info "Found ${#CANDIDATES[@]} of them:"; fi
    for i in "${!CANDIDATES[@]}"; do
        dir=${CANDIDATES[i]%%"$SEP"*}
        printf '  %2d) %s\n      %s%s%s\n' $((i + 1)) "${CANDIDATES[i]#*"$SEP"}" "$DIM" "$(describe_repo "$dir")" "$RESET"
        time=$(repo_timestamp "$dir")
        if ((time > best_time)); then best=$((i + 1)) best_time=$time; fi
    done
    if ((${#CANDIDATES[@]} > 1)); then choice=$(Q=sourceChoice choose "${#CANDIDATES[@]}" "$best"); fi
    SOURCE_DIR=${CANDIDATES[choice - 1]%%"$SEP"*}
    SOURCE_DESC=${CANDIDATES[choice - 1]#*"$SEP"}

    # The disk it's on (through any LUKS/LVM layers), to point it out in
    # the disk list. findmnt shows a btrfs subvolume as dev[/subvol].
    local source_dev
    source_dev=$(findmnt -nro SOURCE -T "$SOURCE_DIR" 2>/dev/null) || source_dev=''
    source_dev=${source_dev%%\[*}
    if [[ $source_dev == /dev/* ]]; then
        SOURCE_DISK=$(lsblk -nsrpo NAME,TYPE "$source_dev" 2>/dev/null | awk '$2 == "disk" { print $1; exit }') || SOURCE_DISK=''
    fi
}

# Files copied off a FAT/exFAT stick all come out executable, which would
# show up in ~/.succubi-os as a mode change on every file. Restores the modes git
# recorded, or plain 644 (755 for scripts) without git.
fix_modes() {
    local dir=$1 entry asked=''
    find "$dir" -name .git -prune -o -type d -exec chmod 755 {} + -o -type f -exec chmod 644 {} +
    if [[ -e $dir/.git ]]; then
        if ! command -v git >/dev/null; then
            info "No git on this ISO: fetching it to restore the file modes git recorded (needs the internet)."
        fi
        if run_git -c safe.directory='*' -C "$dir" ls-files -s -z >"$WORK/modes" 2>/dev/null; then
            # An index that lists nothing (git init and no more) has no
            # modes to give: the *.sh rule below applies, as without git.
            if [[ -s $WORK/modes ]]; then asked=1; fi
            # A file git lists may be gone from the copy (deleted and not
            # committed, or an age key just left out).
            while IFS= read -r -d '' entry; do
                if [[ $entry == 100755\ * && -f $dir/${entry#*$'\t'} ]]; then chmod 755 "$dir/${entry#*$'\t'}"; fi
            done <"$WORK/modes"
        else
            warn "Couldn't ask git for the file modes it recorded: only *.sh files are made executable, so \`git status\` in ~/.succubi-os may show mode changes."
        fi
        rm -f "$WORK/modes"
    fi
    # No .git, nothing in its index, or no git to ask (none on the ISO and
    # none to fetch).
    if [[ -z $asked ]]; then
        find "$dir" -name '*.sh' -type f -exec chmod 755 {} +
    fi
}

# ---- age_key_files ----
# age_key_files DIR — the files under DIR that hold an age private key,
# NUL-separated. A key anywhere in a file counts (a line of its own, an
# .envrc's export), of either kind (AGE-SECRET-KEY-1... and the
# post-quantum AGE-SECRET-KEY-PQ-1...), also in a file saved as UTF-16
# (what `age-keygen > key.txt` writes in Windows PowerShell): hence the
# optional NUL after every character. Files over 1 MiB aren't read: a key
# file is a few lines, and an ISO left in the folder would be read whole.
# Not the boot test's key, which is public on purpose and part of the repo.
# Needs a grep with -P (strip_age_keys checks; deploy brings its own).
# This block is also `deploy`'s, which takes it from this file
# (modules/system/nix.nix): there is one rule, not two.
age_key_files() {
    local dir=$1 file
    local re='A\x00?G\x00?E\x00?-\x00?S\x00?E\x00?C\x00?R\x00?E\x00?T\x00?-\x00?K\x00?E\x00?Y\x00?-\x00?(P\x00?Q\x00?-\x00?)?1\x00?([0-9A-Z]\x00?){50}'
    # From inside DIR, so its own name is never read as a pattern, whatever
    # characters it has. Only DIR's own .git is skipped, not one further in.
    while IFS= read -r -d "" file; do
        if [[ $file != ./tests/secrets/test-age-key.txt ]]; then printf '%s\0' "$dir/${file#./}"; fi
    done < <(cd "$dir" && find . -path ./.git -prune -o -type f -size -1025k \
        -exec grep -lZaP "$re" {} + 2>/dev/null || true)
}
# ---- age_key_files ----

# An age private key kept in the repo folder on the stick (find_age_key
# reads it from there) must not come along: the build copy is copied into
# the world-readable Nix store when it's evaluated, and the whole copy
# becomes ~/.succubi-os, one `git add` away from a repo someone else reads.
strip_age_keys() {
    local dir=$1 file
    # Without -P the search would find nothing and say nothing, and the
    # key would go into the Nix store.
    grep -qaP 'k\x00?' <<<k 2>/dev/null \
        || die "This system's grep has no -P (Perl patterns), which the search for age keys in the copy needs. Run this from the NixOS installer ISO."
    while IFS= read -r -d '' file; do
        rm -f "$file"
        info "Left ${file#"$dir"/} out of the copy: it holds an age key (the key is installed separately)."
    done < <(age_key_files "$dir")
}

# drop_foreign_git COPY SOURCE — COPY is the copy made of the repo folder
# SOURCE.
# A .git that isn't a folder points at a repo elsewhere: a symlink,
# or a one-line file naming it (a worktree, a submodule). On the
# installed system it would point nowhere, or, with that repo still
# mounted here, git would write to it. Installed without history
# instead, unless the file names a folder inside the repo folder
# itself (git init --separate-git-dir), which comes along: the
# pointer, which git writes as a full path, is then rewritten
# relative to the copy, so it still works in ~/.succubi-os.
drop_foreign_git() {
    local copy=$1 source=$2
    local gitdir='' inside=''
    if [[ -L $copy/.git ]]; then
        gitdir=outside
    elif [[ -f $copy/.git ]]; then
        gitdir=$(sed -n '1s/^gitdir: //p' "$copy/.git") || gitdir=''
        gitdir=${gitdir%$'\r'}
        if [[ $gitdir == /* ]]; then
            inside=$(realpath -m --relative-base="$(realpath "$source")" "$gitdir") || inside=''
        elif [[ -n $gitdir ]]; then
            inside=$(realpath -m --relative-base="$(realpath "$copy")" "$copy/$gitdir") || inside=''
        fi
        # Outside the folder, --relative-base leaves a full path.
        if [[ -n $inside && $inside != /* && $inside != . && -d $copy/$inside ]]; then
            printf 'gitdir: %s\n' "$inside" >"$copy/.git"
            gitdir=''
        else
            gitdir=outside
        fi
    fi
    if [[ -n $gitdir ]]; then
        rm -f "$copy/.git"
        NO_HISTORY=1
        info "This copy's .git points at a repo outside it (a git worktree, a symlink): it's installed without git history."
    fi
}

# The config repo to build: the one found, or a new one from the OS's
# template (which has no machines yet; choose_host makes the first).
NEW_CONFIG=0

copy_source() {
    rm -rf "$SRC_COPY" "$CONFIG_DIR"
    mkdir -p "$SRC_COPY"
    if ((NEW_CONFIG)); then
        cp -r "$OS_DIR/templates/config"/. "$SRC_COPY"/
        # Out of the Nix store, where nothing can be written to.
        chmod -R u+w "$SRC_COPY"
        mkdir -p "$SRC_COPY/hosts"
    else
        cp -a "$SOURCE_DIR"/. "$SRC_COPY"/
        rm -f "$SRC_COPY"/result "$SRC_COPY"/result-*
        drop_foreign_git "$SRC_COPY" "$SOURCE_DIR"
        strip_age_keys "$SRC_COPY"
    fi
    fix_modes "$SRC_COPY"
    # Built without .git: a git flake only sees tracked files, and this has
    # to build whatever is on the stick.
    cp -a "$SRC_COPY" "$CONFIG_DIR"
    rm -rf "$CONFIG_DIR/.git"
    build_lock
    if ((NEW_CONFIG)); then
        ok "A new config, in $WORK."
    else
        ok "Using $SOURCE_DESC, copied to $WORK."
    fi
    if ((!ONLINE)) && ! core_install; then
        die "Not online, and this install downloads the whole system${ELSEWHERE:+ (or waits for another machine to send it)}: connect to a network first (nmtui)."
    fi
}

# The flake.lock the machine is built with: the one that makes the OS
# this script is part of the config's succubi-os input (the package this
# runs from carries it; from a checkout, the OS works it out:
# installer/config-lock.nix).
# Whatever commit the config's own flake.lock pins isn't asked of GitHub,
# so an install needs no internet and is the OS on the stick, the one
# whose modules were just offered. The config's own lock is left as it is
# in the copy that's installed (place_config).
#
# LOCK_PINNED: that lock names a commit GitHub has, and so is one a new
# config repo can keep. Built from a tree with changes that were never
# committed, it points at a copy in this system's store instead (the one
# node of "type": "path" a lock of ours can have).
LOCK_PINNED=0
build_lock() {
    local lock=$CONFIG_DIR/flake.lock
    rm -f "$lock"
    if [[ -n $STICK_LOCK && -f $STICK_LOCK && $OS_DIR == "$(realpath "$STICK_REPO" 2>/dev/null)" ]]; then
        cat "$STICK_LOCK" >"$lock"
    else
        nix eval --raw "$OS_FLAKE#lib.configLock" >"$lock" 2>"$WORK/lock.log" \
            || die "Couldn't work out the flake.lock that builds a machine with the SuccubiOS in $OS_DIR ($WORK/lock.log has why)."
    fi
    LOCK_PINNED=1
    if grep -qE '"type": ?"path"' "$lock"; then LOCK_PINNED=0; fi
}

# --- The machine ---

HOST='' # the machine being installed: its folder in hosts/

# host_file — the machine's own variables.nix.
host_file() { printf '%s\n' "$CONFIG_DIR/hosts/$HOST/variables.nix"; }

# vars_eval DIR EXPR — prints EXPR (a string), with `v` bound to the
# variables of the machine whose folder is DIR, merged as flake.nix does
# (hostVars): the OS's variables.nix, then the config's own user.json and
# variables.nix, when it has them, then the machine's user.json and its
# variables.nix.
vars_eval() {
    nix eval --impure --raw --expr "let os = $OS_DIR; root = $CONFIG_DIR; host = $1; json = file: if builtins.pathExists file then builtins.fromJSON (builtins.readFile file) else { }; nix = file: if builtins.pathExists file then import file else { }; v = import (os + \"/variables.nix\") // json (root + \"/user.json\") // nix (root + \"/variables.nix\") // json (host + \"/user.json\") // import (host + \"/variables.nix\"); in $2" 2>/dev/null
}

# host_eval EXPR — the same for the machine being installed.
host_eval() { vars_eval "$CONFIG_DIR/hosts/$HOST" "$1"; }

# set_host_line NAME VALUE — rewrites the machine's one-line `NAME = ...;`
# to `NAME = VALUE;` (VALUE in Nix syntax: true, "amd", [ "amd" ], ...).
set_host_line() {
    local name=$1 value=$2 file lines
    file=$(host_file)
    lines=$(grep -cE "^[[:space:]]*$name = .*;[[:space:]]*$" "$file") || true
    [[ $lines == 1 ]] || die "hosts/$HOST/variables.nix has ${lines:-0} one-line '$name = ...;' entries instead of one; set it there by hand."
    value=${value//\\/\\\\}
    value=${value//&/\\&}
    value=${value//|/\\|}
    sed -i -E "s|^([[:space:]]*$name = ).*;([[:space:]]*)$|\1$value;\2|" "$file"
}

# pin_host_key — makes the new system's SSH host key now, instead of
# leaving it to sshd's first start, and pins it as the machine's
# sshHostKey: what logs in to it checks it by that key
# (modules/system/ssh.nix). Only on a machine that runs an
# SSH server (a non-empty sshAuthorizedKeys); sshd keeps an existing key.
pin_host_key() {
    local key=$TARGET/etc/ssh/ssh_host_ed25519_key
    [[ $(host_eval 'toString (builtins.length v.sshAuthorizedKeys)') != 0 ]] || return 0
    if ! grep -qE '^[[:space:]]*sshHostKey = .*;[[:space:]]*$' "$(host_file)"; then
        warn "hosts/$HOST/variables.nix has no 'sshHostKey = ...;' line, so its SSH host key isn't pinned."
        return 0
    fi
    mkdir -p "$TARGET/etc/ssh"
    rm -f "$key" "$key.pub"
    ssh-keygen -q -t ed25519 -N '' -C "root@$HOST" -f "$key"
    set_host_line sshHostKey "\"$(cut -d' ' -f1,2 "$key.pub")\""
    ok "hosts/$HOST: sshHostKey pinned. The machines that log in to this one check it by that key once they have this change too."
}

# What this machine actually has, read from sysfs.
DETECTED_LAPTOP=0 DETECTED_CPU='' DETECTED_GPUS=''
DETECTED_MAKER=''  # the maker as the firmware names it: "ASUSTeK COMPUTER INC."
DETECTED_VENDOR='' # that maker's `vendor` value: "asus", or empty for none
declare -gA DETECTED_BUS_IDS=() # GPU vendor -> "PCI:bus:device:function"

detect_hardware() {
    local supply dev addr vendor bus_id
    local -A found=()
    DETECTED_LAPTOP=0 DETECTED_CPU='' DETECTED_GPUS=''
    DETECTED_MAKER='' DETECTED_VENDOR=''
    DETECTED_BUS_IDS=()
    # A laptop has a system battery (a mouse's or headset's is "Device"
    # scope), or says so in its DMI chassis type.
    for supply in /sys/class/power_supply/*; do
        if [[ $(cat "$supply/type" 2>/dev/null) == Battery && $(cat "$supply/scope" 2>/dev/null) != Device ]]; then
            DETECTED_LAPTOP=1
        fi
    done
    case $(cat /sys/class/dmi/id/chassis_type 2>/dev/null) in
        8 | 9 | 10 | 11 | 14 | 30 | 31 | 32) DETECTED_LAPTOP=1 ;; # portable, laptop, notebook, ..., convertible
    esac
    case $(grep -m 1 '^vendor_id' /proc/cpuinfo 2>/dev/null) in
        *GenuineIntel*) DETECTED_CPU=intel ;;
        *AuthenticAMD*) DETECTED_CPU=amd ;;
    esac
    # The maker, for `vendor`: a value only for the ones a module does
    # something for (system/power.nix), nothing for every other.
    DETECTED_MAKER=$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null) || DETECTED_MAKER=''
    case ${DETECTED_MAKER,,} in
        asus*) DETECTED_VENDOR=asus ;;
    esac
    # Display controllers (PCI class 0x03xx), by vendor.
    for dev in /sys/bus/pci/devices/*; do
        [[ $(cat "$dev/class" 2>/dev/null) == 0x03* ]] || continue
        case $(cat "$dev/vendor" 2>/dev/null) in
            0x1002) vendor=amd ;;
            0x8086) vendor=intel ;;
            0x10de) vendor=nvidia ;;
            *) continue ;;
        esac
        found[$vendor]=1
        # sysfs names it domain:bus:device.function, in hex; NixOS wants
        # PCI:bus:device:function in decimal (bus@domain outside domain 0).
        addr=${dev##*/}
        if [[ ${addr:0:4} == 0000 ]]; then
            bus_id=$(printf 'PCI:%d:%d:%d' "0x${addr:5:2}" "0x${addr:8:2}" "0x${addr:11:1}")
        else
            bus_id=$(printf 'PCI:%d@%d:%d:%d' "0x${addr:5:2}" "0x${addr:0:4}" "0x${addr:8:2}" "0x${addr:11:1}")
        fi
        # Two GPUs from one vendor: the one the firmware booted on.
        if [[ -z ${DETECTED_BUS_IDS[$vendor]-} || $(cat "$dev/boot_vga" 2>/dev/null) == 1 ]]; then
            DETECTED_BUS_IDS[$vendor]=$bus_id
        fi
    done
    for vendor in amd intel nvidia; do
        if [[ -n ${found[$vendor]-} ]]; then DETECTED_GPUS+="${DETECTED_GPUS:+ }$vendor"; fi
    done
}

# One line about a machine in hosts/: laptop or desktop, CPU, GPUs, keyboard.
describe_host() {
    local description
    description=$(vars_eval "$CONFIG_DIR/hosts/$1" '(if v.isLaptop then "laptop" else "desktop") + ", " + v.cpu + " CPU, GPUs: " + toString v.gpus + ", keyboard: " + v.keyboardLayout + (if v.keyboardVariant != "" then " " + v.keyboardVariant else "") + (if v.keyboardModel != "" then " (" + v.keyboardModel + ")" else "")') || description='(its variables.nix does not evaluate)'
    printf '%s\n' "$description"
}

# How closely a machine in hosts/ matches the detected hardware (0-4).
host_score() {
    local facts score=0
    facts=$(vars_eval "$CONFIG_DIR/hosts/$1" '(if v.isLaptop then "1" else "0") + " " + v.cpu + " " + toString (builtins.sort builtins.lessThan v.gpus)') || facts=''
    if [[ ${facts%% *} == "$DETECTED_LAPTOP" ]]; then score=$((score + 1)); fi
    facts=${facts#* }
    if [[ ${facts%% *} == "$DETECTED_CPU" ]]; then score=$((score + 1)); fi
    if [[ ${facts#* } == "$DETECTED_GPUS" ]]; then score=$((score + 2)); fi
    printf '%s\n' "$score"
}

# The machine a new one starts from when it isn't a copy of one of the
# config's own: the OS's hosts/example.
STANDARD="SuccubiOS's standard settings"

# new_host NAME [TEMPLATE] — sets up hosts/NAME as a copy of
# hosts/TEMPLATE's variables, or of the OS's hosts/example without one.
# Its hardware-configuration.nix is generated later (check_hardware_config).
new_host() {
    local name=$1 template=${2-} from label
    if [[ -n $template ]]; then
        from=$CONFIG_DIR/hosts/$template label="$template's settings"
    else
        from=$OS_DIR/hosts/example template=example label=$STANDARD
    fi
    mkdir -p "$CONFIG_DIR/hosts/$name"
    # The template's opening "# name: description" paragraph, if it has
    # one, is about the template: replaced with one about the copy.
    awk -v name="$name" -v template="$template" -v label="$label" '
        NR == 1 && index($0, "# " template ": ") == 1 {
            print "# " name ": set up by fresh-install.sh, from " label "."
            skip = 1; next
        }
        skip && /^# / { next }
        { skip = 0 }
        { print }
    ' "$from/variables.nix" >"$CONFIG_DIR/hosts/$name/variables.nix"
    # Who uses it, to start with: the template's user, unless the config
    # says who uses all of its machines (a user.json of its own).
    if [[ -f $from/user.json && ! -f $CONFIG_DIR/user.json ]]; then
        cat "$from/user.json" >"$CONFIG_DIR/hosts/$name/user.json"
    fi
    ok "hosts/$name: new, starting from $label."
    NEW_HOST=1
}

# list_hosts [REPO] — the machines in hosts/, sorted (a glob would put
# box-laptop/ before box/, since - sorts before /).
list_hosts() {
    local file
    for file in "${1:-$CONFIG_DIR}"/hosts/*/variables.nix; do
        file=${file%/variables.nix}
        printf '%s\n' "${file##*/}"
    done | LC_ALL=C sort
}

choose_host() {
    step "Which machine this is"
    local hosts=("$CONFIG_DIR"/hosts/*/variables.nix)
    detect_hardware
    info "This one: $( ((DETECTED_LAPTOP)) && echo laptop || echo desktop), ${DETECTED_CPU:-unknown} CPU, GPUs: ${DETECTED_GPUS:-none found}"

    if [[ -n ${GIVEN[newHost.name]+x} ]]; then
        given_new_host
    elif [[ -n $HOST_ARG && ${#hosts[@]} == 0 ]]; then
        # A config with no machines yet: the name is the new one's.
        named_new_host "$HOST_ARG" "--host $HOST_ARG"
    elif [[ -n $HOST_ARG ]]; then
        [[ -f $CONFIG_DIR/hosts/$HOST_ARG/variables.nix ]] || die "--host $HOST_ARG: there's no hosts/$HOST_ARG/variables.nix."
        HOST=$HOST_ARG
    else
        pick_host
    fi
    # Everything after this reads the machine's variables, so they have to
    # evaluate.
    host_eval 'toString v.isLaptop' >/dev/null || die "hosts/$HOST/variables.nix doesn't evaluate; \`nix eval --file $(host_file)\` shows why."
    ok "$HOST: $(describe_host "$HOST")"
}

# hostname_problem NAME — why NAME can't be a new machine's, or nothing.
hostname_problem() {
    if [[ ! $1 =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]]; then
        echo "Not a valid hostname."
    elif [[ -e $CONFIG_DIR/hosts/$1 ]]; then
        echo "hosts/$1 already exists."
    fi
}

# named_new_host NAME SAID [TEMPLATE] — the new machine NAME, as an option
# or an answers file (SAID, for the error) asks for it.
named_new_host() {
    local name=$1 said=$2 template=${3-} problem
    problem=$(hostname_problem "$name")
    [[ -z $problem ]] || die "$said: $problem"
    new_host "$name" "$template"
    HOST=$name
}

# The new machine an answers file asks for (its newHost): a copy of the
# machine `from` names, or of the OS's standard one without it.
given_new_host() {
    local name=${GIVEN[newHost.name]} template=${GIVEN[newHost.from]-}
    [[ -z $template || -f $CONFIG_DIR/hosts/$template/variables.nix ]] \
        || die "--answers: newHost.from \"$template\" isn't a machine in hosts/ to copy."
    named_new_host "$name" "--answers: newHost.name \"$name\"" "$template"
}

# The machine menu, or a new machine. A config with no machines yet goes
# straight to the new one.
pick_host() {
    local -a hosts=()
    local name i n score best=1 best_score=-1 choice template='' problem
    mapfile -t hosts < <(list_hosts)

    if ((${#hosts[@]})); then
        for i in "${!hosts[@]}"; do
            score=$(host_score "${hosts[i]}")
            if ((score > best_score)); then best=$((i + 1)) best_score=$score; fi
        done
        for i in "${!hosts[@]}"; do
            printf '  %2d) %-18s %s%s\n' $((i + 1)) "${hosts[i]}" "$(describe_host "${hosts[i]}")" \
                "$([[ $((i + 1)) == "$best" && $best_score == 4 ]] && echo "  ← matches")"
        done
        n=$((${#hosts[@]} + 1))
        printf '  %2d) %s\n' "$n" "a new machine"
        choice=$(Q=hostChoice choose "$n" "$best")

        if ((choice < n)); then
            HOST=${hosts[choice - 1]}
            return 0
        fi
    else
        info "This config has no machines yet: this is its first."
    fi
    while true; do
        name=$(Q=newHost.name ask "Name for it (its hostname too: lowercase letters, digits, dashes)")
        problem=$(hostname_problem "$name")
        [[ -n $problem ]] || break
        warn "$problem"
    done
    if ((${#hosts[@]})); then
        info "Start from which settings (keyboard, monitors, modules left out)?"
        for i in "${!hosts[@]}"; do printf '  %2d) %s\n' $((i + 1)) "${hosts[i]}'s"; done
        printf '  %2d) %s\n' "$n" "$STANDARD"
        choice=$(Q=templateChoice choose "$n" "$best")
        if ((choice < n)); then template=${hosts[choice - 1]}; fi
    fi
    new_host "$name" "$template"
    HOST=$name
}

# --- Who uses it ---

# Who the machine is installed for, as its files say (read_user).
USERNAME='' FULL_NAME='' TIME_ZONE='' LOCALE=''

# zones — every time zone's name, from the ISO's own list; nothing on an
# ISO without one. The same list `succubi-settings` checks against
# (modules/system/settings.nix).
zones() { awk '$1 == "Z" { print $2 } $1 == "L" { print $3 }' /etc/zoneinfo/tzdata.zi 2>/dev/null | LC_ALL=C sort -u || true; }

# locales — every language glibc can be built for, as "pt_BR.UTF-8": it
# has a file for each, next to the libc this very script runs on. Nothing
# where those can't be found.
locales() {
    local libc
    libc=$(grep -m 1 -o '/[^ ]*/lib/libc\.so\.6$' /proc/self/maps 2>/dev/null) || return 0
    find "${libc%/lib/libc.so.6}/share/i18n/locales" -maxdepth 1 -type f -printf '%f\n' 2>/dev/null \
        | grep -xE '[a-z]{2,3}_[A-Z]{2}' | sed 's/$/.UTF-8/' | LC_ALL=C sort || true
}

# near LIST WORD — up to 8 of LIST's lines with WORD in them, in one line.
near() { grep -iF -- "$2" <<<"$1" | head -n 8 | paste -sd' ' - || true; }

# read_user — USERNAME, FULL_NAME, TIME_ZONE and LOCALE as the machine's
# files have them now.
read_user() {
    local -a values=()
    mapfile -t values < <(host_eval 'builtins.concatStringsSep "\n" [ v.username v.userDescription v.timeZone v.defaultLocale ]')
    ((${#values[@]} == 4)) || die "Couldn't read who uses $HOST (username, userDescription, timeZone, defaultLocale) from user.json."
    USERNAME=${values[0]} FULL_NAME=${values[1]} TIME_ZONE=${values[2]} LOCALE=${values[3]}
}

# Shows who the machine would be installed for (its own user.json's user,
# or the one in a user.json the config's machines share) and asks whether
# that's right: yes by default for a machine already in hosts/, no for a
# new one, which starts as a copy. On a no it asks for the username, the
# name and the time zone, and they become the machine's own
# hosts/<name>/user.json: only this machine changes. Once installed,
# `succubi-settings` changes all but the username.
#
# The language is shown and not asked: only English (United States) is
# supported so far. The machine keeps the one its config says, and an
# answers file that names one is taken at its word, as the config is.
choose_user() {
    local answer=y username name zone locale list close file merged
    step "Who uses this machine"
    read_user
    printf '    %-10s %s\n' Username "$USERNAME" Name "$FULL_NAME" "Time zone" "$TIME_ZONE" Language "$LOCALE"
    [[ -n ${GIVEN[user.locale]+x} ]] || info "The language isn't asked: only English (United States) is supported at the moment."
    if ((NEW_HOST)); then answer=n; fi
    if ((UNATTENDED)); then
        # Who the answers say, or else who the files say. With only some
        # of the four given, the rest stay.
        [[ -n ${GIVEN[user.username]+x}${GIVEN[user.name]+x}${GIVEN[user.timeZone]+x}${GIVEN[user.locale]+x} ]] || return 0
    elif confirm "Is that who it's for?" "$answer"; then
        return 0
    fi

    info "Enter keeps what's in the brackets."
    while true; do
        username=$(Q=user.username ask "Username (lowercase letters, digits, - and _)" "$USERNAME")
        if [[ ! $username =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; then
            warn "A username starts with a lowercase letter and has only lowercase letters, digits, - and _ (32 at most)."
        elif [[ $username == root ]]; then
            warn "root is the administrator's account; pick another."
        else
            break
        fi
    done
    while true; do
        name=$(Q=user.name ask "Full name" "$FULL_NAME")
        if [[ -z $name || ${#name} -gt 100 || $name == *[:[:cntrl:]]* ]]; then
            warn "A name of 1 to 100 characters, without a colon."
        else
            break
        fi
    done
    list=$(zones)
    while true; do
        zone=$(Q=user.timeZone ask "Time zone (as in America/Sao_Paulo)" "$TIME_ZONE")
        if [[ -n $list ]]; then
            if grep -qxF -- "$zone" <<<"$list"; then break; fi
            close=$(near "$list" "$(tr ' ' _ <<<"${zone##*/}")")
            warn "'$zone' isn't a time zone.${close:+ Close to it: $close}"
        elif [[ $zone =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ ]]; then
            break
        else
            warn "A time zone is written like America/Sao_Paulo."
        fi
    done
    locale=$LOCALE
    list=$(locales)
    while [[ -n ${GIVEN[user.locale]+x} ]]; do
        locale=$(Q=user.locale ask "Language (as in pt_BR or en_US)" "$LOCALE")
        # "pt_BR" for "pt_BR.UTF-8".
        if [[ $locale != *.* ]]; then locale+=.UTF-8; fi
        if [[ -n $list ]]; then
            if grep -qxF -- "$locale" <<<"$list"; then break; fi
            close=$(near "$list" "${locale%%.*}")
            warn "'$locale' isn't a language this can install.${close:+ Close to it: $close}"
        elif [[ $locale =~ ^[a-z]{2,3}_[A-Z]{2}\.UTF-8$ ]]; then
            break
        else
            warn "A language is written like pt_BR: the language, then the country."
        fi
    done

    # JSON by hand (the ISO may have no jq): the name is the only one that
    # can hold a quote or a backslash.
    file=$CONFIG_DIR/hosts/$HOST/user.json
    merged=${name//\\/\\\\}
    printf '{\n  "username": "%s",\n  "userDescription": "%s",\n  "timeZone": "%s",\n  "defaultLocale": "%s"\n}\n' \
        "$username" "${merged//\"/\\\"}" "$zone" "$locale" >"$WORK/user.json"
    if [[ -f $file ]]; then
        # What else the machine's file says (its own sshAuthorizedKeys) stays.
        merged=$(nix eval --impure --json --expr "builtins.fromJSON (builtins.readFile $file) // builtins.fromJSON (builtins.readFile $WORK/user.json)" 2>/dev/null) \
            || die "Couldn't add them to hosts/$HOST/user.json; put them there by hand (they're in $WORK/user.json)."
        printf '%s\n' "$merged" >"$WORK/user.json"
    fi
    mv "$WORK/user.json" "$file"
    read_user
    if [[ "$USERNAME|$FULL_NAME|$TIME_ZONE|$LOCALE" != "$username|$name|$zone|$locale" ]]; then
        warn "hosts/$HOST/variables.nix sets some of these itself, and what it says is what's installed."
    fi
    ok "hosts/$HOST/user.json: $USERNAME ($FULL_NAME), $TIME_ZONE, $LOCALE."
}

# Asks whether it's a laptop, and brings the machine's cpu, vendor, gpus and
# NVIDIA bus IDs in line with the hardware that's actually here.
check_machine() {
    local laptop answer=n cpu maker wanted wanted_from gpus nix_list ids vendor missing=''
    if ((DETECTED_LAPTOP)); then answer=y; fi
    if Q=laptop confirm "Is this machine a laptop?" "$answer"; then laptop=true; else laptop=false; fi
    if [[ $(host_eval 'if v.isLaptop then "true" else "false"') != "$laptop" ]]; then
        set_host_line isLaptop "$laptop"
        ok "hosts/$HOST: isLaptop = $laptop."
    fi

    cpu=$(host_eval v.cpu) || cpu=''
    if [[ -n $DETECTED_CPU && $cpu != "$DETECTED_CPU" ]]; then
        warn "hosts/$HOST says cpu = \"$cpu\", but this machine's CPU is $DETECTED_CPU."
        if confirm "Change it to \"$DETECTED_CPU\"?" y; then set_host_line cpu "\"$DETECTED_CPU\""; fi
    fi

    # vendor turns on a laptop maker's own controls (system/power.nix), so
    # it's only set on a laptop: a desktop built on an ASUS motherboard
    # reports ASUS too, and has none of them. A machine set up from a copy
    # of another starts with that one's value, whatever made it.
    maker=$(host_eval 'v.vendor or ""') || maker=''
    wanted=''
    if [[ $laptop == true ]]; then wanted=$DETECTED_VENDOR; fi
    if [[ $maker != "$wanted" ]]; then
        if [[ $laptop != true ]]; then
            warn "hosts/$HOST says vendor = \"$maker\", which is for laptops; this is a desktop."
        else
            # The firmware's name can end in a dot of its own ("... INC.").
            wanted_from=${DETECTED_MAKER%.}
            warn "hosts/$HOST says vendor = \"$maker\", but this laptop's maker is ${wanted_from:-unknown}."
        fi
        if confirm "Change it to \"$wanted\"?" y; then set_host_line vendor "\"$wanted\""; fi
    fi

    gpus=$(host_eval 'toString (builtins.sort builtins.lessThan v.gpus)') || gpus=''
    if [[ -n $DETECTED_GPUS && $gpus != "$DETECTED_GPUS" ]]; then
        warn "hosts/$HOST says gpus = [ $gpus ], but this machine has: $DETECTED_GPUS."
        if confirm "Change it to what's here?" y; then
            nix_list=''
            for vendor in $DETECTED_GPUS; do nix_list+=" \"$vendor\""; done
            set_host_line gpus "[$nix_list ]"
            gpus=$DETECTED_GPUS
        fi
    fi

    # NVIDIA next to integrated graphics: PRIME needs both PCI addresses.
    if [[ " $gpus " == *" nvidia "* && ( " $gpus " == *" amd "* || " $gpus " == *" intel "* ) ]]; then
        ids=''
        for vendor in $gpus; do
            if [[ -n ${DETECTED_BUS_IDS[$vendor]-} ]]; then
                ids+=" $vendor = \"${DETECTED_BUS_IDS[$vendor]}\";"
            else
                missing+=" $vendor"
            fi
        done
        if [[ -z $missing ]]; then
            set_host_line gpuBusIds "{$ids }"
            ok "hosts/$HOST: gpuBusIds = {$ids }, for NVIDIA PRIME."
        else
            warn "No PCI address found for:$missing. Set gpuBusIds in hosts/$HOST/variables.nix by hand (lspci -D)."
        fi
    fi
}

# The keyboard an answers file gives (the install window asks; a terminal
# install keeps the one in the machine's variables.nix, which a new
# machine copies from another): the layout, variant and model Hyprland
# uses, and the consoles' keymap, each only when given.
given_keyboard() {
    local key name
    for key in layout:keyboardLayout variant:keyboardVariant model:keyboardModel console:consoleKeyMap; do
        name=${key#*:} key=keyboard.${key%%:*}
        [[ -n ${GIVEN[$key]+x} ]] || continue
        [[ ${GIVEN[$key]} =~ ^[A-Za-z0-9_-]*$ ]] || die "--answers: $key \"${GIVEN[$key]}\" isn't a keyboard name (letters, digits, - and _)."
        if [[ $(host_eval "v.$name") != "${GIVEN[$key]}" ]]; then
            set_host_line "$name" "\"${GIVEN[$key]}\""
            ok "hosts/$HOST: $name = \"${GIVEN[$key]}\"."
        fi
    done
}

# Set by new_host: this install made the machine's folder in hosts/.
NEW_HOST=0
# The summary's line about it.
SSH_STATUS=''

# choose_remote_access — whether the keys in the machine's
# sshAuthorizedKeys (from its user.json, or the one the config's machines
# share) may log in to it over SSH, as the user and as root
# (modules/system/ssh.nix). Yes by default for a machine already in
# hosts/; no for a new one, which starts as a copy. No (or --no-ssh) empties the machine's own
# sshAuthorizedKeys, so it runs no SSH server at all.
choose_remote_access() {
    local count keys names answer=y
    count=$(host_eval 'toString (builtins.length v.sshAuthorizedKeys)') || count=0
    if [[ $count == 0 ]]; then
        SSH_STATUS='off (sshAuthorizedKeys is empty)'
        return 0
    fi
    keys=$(host_eval 'builtins.concatStringsSep "\n" v.sshAuthorizedKeys') || keys=''
    # Each key by its comment ("maria@desktop"), or its start if it has none.
    names=$(awk 'NF { print ($3 != "" ? $3 : $1 " " substr($2, 1, 16) "...") }' <<<"$keys" | paste -sd, - | sed 's/,/, /g')
    step "Remote access"
    info "hosts/$HOST lets these SSH keys log in to the machine, as $USERNAME and as root,"
    info "with no password: ${names:-$count key(s)}."
    info "That's for helping from afar, and for deploying to it from another machine."
    if ((NEW_HOST)); then answer=n; fi
    if ((!NO_SSH)) && Q=ssh confirm "Allow remote access over SSH?" "$answer"; then
        SSH_STATUS="on, for: $names"
        return 0
    fi
    disable_ssh
    SSH_STATUS='off: no SSH server'
}

# disable_ssh — an empty sshAuthorizedKeys in the machine's own
# variables.nix (over the shared user.json's), and no pinned host key, since
# there's no SSH server to have one.
disable_ssh() {
    local file last
    file=$(host_file)
    if grep -qE '^[[:space:]]*sshAuthorizedKeys = .*;[[:space:]]*$' "$file"; then
        set_host_line sshAuthorizedKeys '[ ]'
    elif grep -qE '^[[:space:]]*sshAuthorizedKeys =' "$file"; then
        die "hosts/$HOST/variables.nix sets sshAuthorizedKeys over several lines; make it [ ] there by hand."
    else
        last=$(grep -n '^}[[:space:]]*$' "$file" | tail -n 1 | cut -d: -f1)
        [[ -n $last ]] || die "hosts/$HOST/variables.nix has no closing '}' line to add sshAuthorizedKeys before; set it there by hand."
        awk -v last="$last" 'NR == last {
            print ""
            print "  # No remote access (fresh-install.sh): nothing logs in to this"
            print "  # machine over SSH, so it runs no SSH server (system/ssh.nix)."
            print "  sshAuthorizedKeys = [ ];"
        } { print }' "$file" >"$file.new" && mv "$file.new" "$file"
    fi
    if grep -qE '^[[:space:]]*sshHostKey = .*;[[:space:]]*$' "$file"; then set_host_line sshHostKey null; fi
    ok "hosts/$HOST: sshAuthorizedKeys = [ ]: no remote access, no SSH server."
}

# Passwords typed from here on have to be the ones the installed system
# expects, so the ISO's keyboard switches to the machine's keymap. US-based
# ones need nothing: the ISO's default US types the same characters (and
# it's what reads the LUKS passphrase at boot too — see system/base.nix).
use_host_keymap() {
    local keymap layout
    # Unattended, nothing is typed here: whoever wrote the answers saw to
    # the keyboard (the install window switches the session's layout).
    ((!UNATTENDED)) || return 0
    keymap=$(host_eval v.consoleKeyMap) || keymap=''
    if [[ -z $keymap || $keymap == us || $keymap == us-* ]]; then return 0; fi
    layout=$(host_eval 'v.keyboardLayout + (if v.keyboardVariant != "" then " " + v.keyboardVariant else "")') || layout=$keymap
    if ((DRY_RUN)); then
        info "$HOST uses a $keymap keyboard; the real run switches the ISO to it before the password questions."
    elif [[ $(tty 2>/dev/null) == /dev/tty[0-9]* ]] && command -v loadkeys >/dev/null && loadkeys "$keymap" >/dev/null 2>&1; then
        ok "Keyboard switched to $keymap, $HOST's layout: passwords typed here are the ones it'll expect."
    else
        warn "$HOST uses a $layout keyboard ($keymap). Switch this session to that layout before the password questions, or the passwords typed here won't match once installed."
    fi
}

AGE_KEY=''      # the verified key, in RAM until it's installed
AGE_KEY_FROM='' # where it was found
AGE_KEYGEN=''
RECIPIENTS=''

# age-keygen isn't on the ISO: built from the OS's own pinned nixpkgs.
get_age_keygen() {
    local out
    if [[ -n $AGE_KEYGEN ]]; then return 0; fi
    if command -v age-keygen >/dev/null; then
        AGE_KEYGEN=age-keygen
        return 0
    fi
    info "Fetching age, to check the keys (this downloads nixpkgs, which the install needs anyway):"
    with_progress "fetching age" "$WORK/age.log" \
        nix build --no-link --print-out-paths --inputs-from "$OS_FLAKE" nixpkgs#age || return 1
    out=$(grep -m 1 '^/nix/store/' "$WORK/age.log") || return 1
    AGE_KEYGEN=$out/bin/age-keygen
}

# try_age_key FILE WHERE — keeps the key in FILE that secrets.yaml is
# encrypted for, if there is one.
try_age_key() {
    local file=$1 where=$2 line public
    [[ -r $file ]] || return 1
    while IFS= read -r line || [[ -n $line ]]; do
        line=${line%$'\r'}
        [[ $line == AGE-SECRET-KEY-1* || $line == AGE-SECRET-KEY-PQ-1* ]] || continue
        public=$(printf '%s\n' "$line" | "$AGE_KEYGEN" -y 2>/dev/null) || continue
        if grep -qxF "$public" <<<"$RECIPIENTS"; then
            (umask 077 && printf '# public key: %s\n%s\n' "$public" "$line" >"$WORK/age-key.txt")
            AGE_KEY=$WORK/age-key.txt AGE_KEY_FROM=$where
            ok "Found it: $where"
            return 0
        fi
    done < <(key_text "$file")
    return 1
}

find_age_key() {
    step "Age key"
    local entry path
    # Both kinds of recipient: age1... and the post-quantum age1pq1....
    RECIPIENTS=$(grep -oE 'age1pq1[0-9a-z]+|age1[0-9a-z]{58}' "$CONFIG_DIR/secrets/secrets.yaml" 2>/dev/null | sort -u) || true
    if [[ -z $RECIPIENTS ]]; then
        info "This config has no age-encrypted secrets/secrets.yaml, so no key to look for."
        return 0
    fi
    info "secrets/secrets.yaml is encrypted for ${RECIPIENTS//$'\n'/, }"
    if [[ -n $AGE_KEY_ARG ]]; then KEY_FILES=("$AGE_KEY_ARG$SEP$AGE_KEY_ARG" "${KEY_FILES[@]}"); fi
    if ((${#KEY_FILES[@]} == 0)); then
        info "No age key on the drives searched."
    elif ! get_age_keygen; then
        warn "Couldn't get age-keygen to check the keys found."
    else
        for entry in "${KEY_FILES[@]}"; do
            if try_age_key "${entry%%"$SEP"*}" "${entry#*"$SEP"}"; then return 0; fi
        done
        warn "None of the age keys found is the one for that. Checked:"
        for entry in "${KEY_FILES[@]}"; do info "  ${entry#*"$SEP"}"; done
    fi
    while true; do
        path=$(ask "Path to the key file, or Enter to install without secrets")
        [[ -n $path ]] || break
        if get_age_keygen && try_age_key "$path" "$path"; then return 0; fi
        warn "That's not it."
    done
    warn "Installing without $SECRETS_MODULE and the modules that need it. docs/installing.md has how to add them back."
}

# --- Someone's own tokens ---

# The stick's personal-secrets/ folder (prepare-usb.sh makes it): where
# the tokens of the person the machine is for (an ~/.npmrc, KEY=value
# lines) are collected before the old system is erased. Next to a config
# repo and never in one, so they don't become part of ~/.succubi-os. They
# ride along in RAM and end up in the new home, for `secrets init` there
# (modules/home/secrets.nix).
PERSONAL_NAMES=(env npmrc) # one file per entry of the secrets file
PERSONAL_DIR=''            # the copy in RAM, when the stick had any
PERSONAL_FOUND=''          # which of them, for the summary

find_personal_secrets() {
    local from='' name dir
    # The one next to the config repo chosen; with a new config, or none
    # there, the first one the search came across.
    if [[ -n ${SOURCE_DIR-} ]]; then from=$(dirname "$SOURCE_DIR")/personal-secrets; fi
    if [[ ! -d $from ]]; then
        from=''
        for dir in "${PERSONAL_DIRS[@]}"; do
            if [[ -d $dir ]]; then from=$dir && break; fi
        done
    fi
    PERSONAL_DIR='' PERSONAL_FOUND=''
    [[ -n $from ]] || return 0
    for name in "${PERSONAL_NAMES[@]}"; do
        # Something in it besides blank space.
        grep -q '[^[:space:]]' "$from/$name" 2>/dev/null || continue
        if [[ -z $PERSONAL_DIR ]]; then
            PERSONAL_DIR=$WORK/personal-secrets
            rm -rf "$PERSONAL_DIR"
            (umask 077 && mkdir -p "$PERSONAL_DIR")
        fi
        # Without Windows line endings, in case they were filled in there.
        (umask 077 && tr -d '\r' <"$from/$name" >"$PERSONAL_DIR/$name")
        PERSONAL_FOUND+="${PERSONAL_FOUND:+, }$name"
    done
    if [[ -n $PERSONAL_FOUND ]]; then
        step "Your own tokens"
        ok "Found on the stick, in personal-secrets/: $PERSONAL_FOUND."
        info "They go to the new home; \`secrets init\` there encrypts them after the first login."
    fi
}

# Into the new home, readable by its user only. Still plain text there
# until `secrets init` runs, which every terminal says until then.
carry_personal_secrets() {
    [[ -n $PERSONAL_DIR && -d $PERSONAL_DIR ]] || return 0
    local home=$TARGET/home/$USERNAME owner dir name
    owner=$(awk -F: -v user="$USERNAME" '$1 == user { print $3 ":" $4 }' "$TARGET/etc/passwd")
    if [[ -z $owner || ! -d $home ]]; then
        warn "No home for $USERNAME in the new system: the tokens from the stick ($PERSONAL_FOUND) weren't carried over. They're still on the stick."
        return 0
    fi
    for dir in "$home/.config" "$home/.config/sops" "$home/.config/sops/incoming"; do
        [[ -d $dir ]] || install -d -m 700 -o "${owner%:*}" -g "${owner#*:}" "$dir"
    done
    for name in "${PERSONAL_NAMES[@]}"; do
        [[ -f $PERSONAL_DIR/$name ]] || continue
        install -m 600 -o "${owner%:*}" -g "${owner#*:}" "$PERSONAL_DIR/$name" "$home/.config/sops/incoming/$name"
    done
    rm -rf "$PERSONAL_DIR"
    ok "/home/$USERNAME/.config/sops/incoming: the tokens from the stick ($PERSONAL_FOUND). After the first login: secrets init"
}

# --- The disk ---

DISK='' DISK_ID='' DISK_DESC='' DISK_HEALTH=''
USER_HASH='' ROOT_HASH=''

# The machine's disks, for choose_disk and --describe: one entry each, in
# lsblk's order, as "disk<SEP>size<SEP>model<SEP>transport<SEP>hotplug<SEP>in use",
# the last being its mount points when it can't be installed on.
DISK_ROWS=()

scan_disks() {
    local disk type size model tran hotplug mounts stopped
    stopped=$(stopped_install_disk)
    DISK_ROWS=()
    while IFS=$SEP read -r -u 3 disk type size model tran hotplug; do
        [[ $type == disk ]] || continue
        case ${disk##*/} in zram* | loop* | ram* | sr* | fd* | nbd*) continue ;; esac
        mounts=$(disk_mounts "$disk")
        if [[ $disk == "$stopped" ]] && only_under_target "$mounts"; then mounts=''; fi
        DISK_ROWS+=("$disk$SEP$size$SEP$(unescape "$model")$SEP$tran$SEP$hotplug$SEP$mounts")
    done 3< <(lsblk_rows -dn -o NAME,TYPE,SIZE,MODEL,TRAN,HOTPLUG)
}

# The disk an install in this live session partitioned and then stopped
# on (what --resume would carry on with), or nothing. Starting over on it
# is allowed: all that holds it is that install's own new system, mounted
# at TARGET, which the next one unmounts before partitioning again
# (free_install_root). Without this, an install that failed left its disk
# "in use", and the only way to another try with other answers was a
# reboot.
stopped_install_disk() {
    [[ -f $WORK/state ]] || return 0
    # shellcheck source=/dev/null
    (source "$WORK/state" && printf '%s\n' "${DISK-}") 2>/dev/null || true
}

# only_under_target MOUNTS: every one of these mount points is TARGET or
# under it. (Swap isn't: "[SWAP]" is the running system using the disk.)
only_under_target() {
    local mount
    for mount in $1; do
        [[ $mount == "$TARGET" || $mount == "$TARGET"/* ]] || return 1
    done
}

choose_disk() {
    step "Disk to install on"
    local configured configured_disk='' row disk size model tran hotplug mounts mark n=0 default='' fixed=0 fixed_n='' choice want i bytes
    local -a pick=() pick_desc=()
    configured=$(host_eval v.disk) || configured=''
    if [[ -n $configured && -e $configured ]]; then configured_disk=$(readlink -f "$configured"); fi

    scan_disks
    for row in "${DISK_ROWS[@]}"; do
        IFS=$SEP read -r disk size model tran hotplug mounts <<<"$row"
        if [[ -n $mounts ]]; then
            printf '   %s-  %-14s %7s  %-24.24s %-5s in use: %s%s\n' "$DIM" "$disk" "$size" "$model" "$tran" "$mounts" "$RESET"
            continue
        fi
        n=$((n + 1))
        pick[n]=$disk pick_desc[n]="$size ${model:-disk}${tran:+, $tran}"
        mark=''
        if [[ $disk == "$configured_disk" ]]; then
            mark+="  ← $HOST's disk"
            default=$n
        fi
        if [[ $disk == "$SOURCE_DISK" ]]; then mark+="  (holds the config copy you picked)"; fi
        printf '  %2d) %-14s %7s  %-24.24s %-5s%s\n' "$n" "$disk" "$size" "$model" "$tran" "$mark"
        printf '      %s%s%s\n' "$DIM" "$(disk_contents "$disk")" "$RESET"
        if [[ $tran != usb && $hotplug != 1 ]]; then fixed=$((fixed + 1)) fixed_n=$n; fi
    done

    if ((n == 0)); then
        if ((DRY_RUN)); then
            warn "No disk to install on (they're all in use), so the disk step is skipped in this dry run."
            return 0
        fi
        die "No disk to install on: every disk is in use. Unmount what's mounted from the one you want, then run this again."
    fi
    # The machine's disk isn't here: default to the only internal one, if so.
    if [[ -z $default && $fixed == 1 ]]; then default=$fixed_n; fi
    # A disk to erase is never a default nobody saw: the answers name it.
    if ((UNATTENDED)) && [[ -z $DISK_ARG ]]; then
        if ((DRY_RUN)); then
            warn "The answers name no disk, so the disk step is skipped in this dry run."
            return 0
        fi
        die "The answers file names no \"disk\" to install on."
    fi

    while true; do
        if [[ -n $DISK_ARG ]]; then
            want=$(readlink -f "$DISK_ARG" 2>/dev/null || true)
            if [[ ! -b $want ]]; then want=$(readlink -f "/dev/$DISK_ARG" 2>/dev/null || true); fi
            choice=''
            for i in "${!pick[@]}"; do
                if [[ ${pick[i]} == "$want" ]]; then choice=$i; fi
            done
            [[ -n $choice ]] || die "--disk $DISK_ARG isn't one of the disks above that can be installed on."
            DISK_ARG=''
        else
            choice=$(Q=diskChoice choose "$n" "$default")
        fi
        DISK=${pick[choice]} DISK_DESC=${pick_desc[choice]}

        bytes=$(lsblk -dnbo SIZE "$DISK")
        if ((bytes < 64 * 1024 ** 3)); then
            warn "$DISK is only ${DISK_DESC%% *}: the system alone takes tens of GB (Steam, the VM, ...)."
            if ! Q=smallDisk confirm "Use it anyway?" n; then
                ((!UNATTENDED)) || die "The answers file doesn't allow a disk that small (its \"smallDisk\")."
                continue
            fi
        fi
        DISK_HEALTH=$(disk_health "$DISK")
        if [[ $DISK_HEALTH == FAILED ]]; then
            warn "SMART says $DISK is failing."
            if ! Q=failingDisk confirm "Install on it anyway?" n; then
                ((!UNATTENDED)) || die "The answers file doesn't allow a failing disk (its \"failingDisk\")."
                continue
            fi
        fi
        break
    done

    DISK_ID=$(disk_id "$DISK")
    if [[ $DISK_ID == /dev/disk/by-path/* || $DISK_ID == "$DISK" ]]; then
        warn "$DISK has no /dev/disk/by-id link; using $DISK_ID, which can change if disks are added or moved."
    fi
    if [[ $DISK_ID == "$configured" ]]; then
        ok "$DISK_ID, already $HOST's disk."
    else
        set_host_line disk "\"$DISK_ID\""
        ok "hosts/$HOST: disk = \"$DISK_ID\" (was ${configured:-unset})."
    fi
    if [[ $DISK == "$SOURCE_DISK" ]]; then
        info "It holds the config you picked, but that's already copied to RAM."
    fi
}

# --- Hardware ---

HW_STATUS='not checked'

check_hardware_config() {
    step "Hardware"
    local current=$CONFIG_DIR/hosts/$HOST/hardware-configuration.nix detected=$WORK/hardware-configuration.nix raw
    local shown=hosts/$HOST/hardware-configuration.nix
    if ! command -v nixos-generate-config >/dev/null || ! {
        # --no-filesystems: disko.nix supplies those. An empty --root keeps
        # it from inspecting mounts at all (which it does even then, and
        # which can fail, e.g. on btrfs without root).
        mkdir -p "$WORK/empty-root"
        raw=$(nixos-generate-config --no-filesystems --show-hardware-config --root "$WORK/empty-root" 2>/dev/null)
    }; then
        [[ -f $current ]] || die "Couldn't detect the hardware (nixos-generate-config), and $shown doesn't exist yet: create it by hand."
        warn "Couldn't detect the hardware (nixos-generate-config); keeping $shown."
        return 0
    fi
    {
        # The header below instead of the generator's, and none of its
        # comments or networking lines (base.nix sets up NetworkManager).
        printf '%s\n' "$HW_HEADER"
        printf '%s\n' "$raw" | sed -e '/^[[:space:]]*#/d' -e '/^[[:space:]]*networking\.\(useDHCP\|interfaces\.\)/d' | cat -s
    } >"$detected"

    # A new machine, or one only ever set up with a placeholder (the
    # laptops, before their first install): nothing to compare against.
    if [[ ! -f $current ]] || grep -q '^# Placeholder' "$current"; then
        cp "$detected" "$current"
        HW_STATUS='generated for this machine'
        ok "$shown: generated for this machine."
        return 0
    fi
    if [[ $(nix_code "$current") == "$(nix_code "$detected")" ]]; then
        HW_STATUS='matches this machine'
        ok "$shown matches this machine."
        return 0
    fi
    info "This machine differs from $shown:"
    diff -u --label committed --label detected "$current" "$detected" | sed 's/^/      /' || true
    if confirm "Use the detected one?" y; then
        cp "$detected" "$current"
        HW_STATUS='regenerated for this machine'
    else
        HW_STATUS='kept the committed one (differs from this machine)'
    fi
}

# The header of a generated hardware-configuration.nix.
# shellcheck disable=SC2016 # the backticks are literal: it's a comment
HW_HEADER='# Generated by `nixos-generate-config` for this machine: initrd kernel
# modules and CPU microcode. Not portable — fresh-install.sh regenerates it
# on the machine it installs.
#
# The disk layout (fileSystems, swapDevices, boot.initrd.luks.devices) is
# deliberately not here: modules/system/disko.nix supplies it. When
# regenerating by hand, drop those parts from the generated file.'

# The code of a Nix file without comments, blank lines or indentation, for
# comparing.
nix_code() { sed -e 's/#.*$//' -e 's/[[:space:]]\+/ /g' -e 's/^ //' -e 's/ $//' "$1" | grep -v '^$' || true; }

NOTES=()

# Things about this machine worth knowing before installing; they don't
# stop anything.
hardware_notes() {
    local connector name output outputs
    local -a connected=() missing=()
    for connector in /sys/class/drm/card*-*; do
        if [[ -r $connector/status && $(<"$connector/status") == connected ]]; then
            name=${connector##*/}
            connected+=("${name#card*-}")
        fi
    done
    ((${#connected[@]})) || return 0
    outputs=$(host_eval 'toString (map (m: m.output) v.monitors)') || return 0
    for output in $outputs; do
        if [[ " ${connected[*]} " != *" $output "* ]]; then missing+=("$output"); fi
    done
    if ((${#missing[@]})); then
        NOTES+=("hosts/$HOST/variables.nix expects monitor output(s) ${missing[*]}, but what's connected is ${connected[*]}. Hyprland lays out unknown outputs automatically; fix the names in its monitors after the first boot.")
    fi
}

# --- Modules ---

MOD_KEYS=() # every module, in file order: "gaming/vr.nix", "home/apps/zen.nix", ...
declare -gA MOD_FILE=() MOD_GROUP=() MOD_REPO=() MOD_ON=() MOD_DESC=() MOD_LOCKED=()
PICK_KEYS=() # picker number -> module

short() { printf '%s\n' "${1%.nix}"; }

is_required() {
    local module
    for module in "${REQUIRED_MODULES[@]}"; do
        if [[ $module == "$1" ]]; then return 0; fi
    done
    return 1
}

# parse_imports FILE KEY_PREFIX GROUP [own] — reads the modules in an
# imports list (a commented-out line isn't one). "# --- Name ---" lines
# start a new group. "# needs: A B" after a module's line names the
# modules it can't be installed without (MODULE_NEEDS).
#
# `own`: the list is a config repo's, not the OS's. A module there is
# described by the comment above its line, and one named like a module of
# the OS is left to the OS's.
parse_imports() {
    local file=$1 prefix=$2 group=$3 own=${4-} line key in_imports=0 above=''
    local re_group='^[[:space:]]*#[[:space:]]*---[[:space:]]*(.*[^[:space:]])[[:space:]]*---'
    local re_import='^[[:space:]]*\./([^[:space:]#]+\.nix)'
    local re_needs='#[[:space:]]*needs:[[:space:]]*([^#]*[^#[:space:]])[[:space:]]*$'
    local re_comment='^[[:space:]]*#[[:space:]]*(.*[^[:space:]])[[:space:]]*$'
    [[ -f $file ]] || return 0
    while IFS= read -r line; do
        if ((!in_imports)); then
            if [[ $line =~ imports[[:space:]]*=[[:space:]]*\[ ]]; then in_imports=1; fi
            continue
        fi
        if [[ $line =~ ^[[:space:]]*\]\; ]]; then break; fi
        if [[ $line =~ $re_group ]]; then
            group=${BASH_REMATCH[1]} above=''
            continue
        fi
        if [[ ! $line =~ $re_import ]]; then
            # The comment above a module's line, joined into one line; a
            # line of anything else ends it.
            if [[ $line =~ $re_comment ]]; then above+=${above:+ }${BASH_REMATCH[1]}; else above=''; fi
            continue
        fi
        key=$prefix${BASH_REMATCH[1]}
        if [[ -n ${MOD_FILE[$key]-} ]]; then
            above=''
            continue
        fi
        MOD_KEYS+=("$key")
        MOD_FILE[$key]=$file MOD_GROUP[$key]=$group
        if [[ -n $own && -n $above ]]; then MOD_DESC[$key]=$above; fi
        above=''
        if [[ $line =~ $re_needs ]]; then MODULE_NEEDS[$key]=${BASH_REMATCH[1]}; fi
    done <"$file"
}

# One-line descriptions, straight from docs/modules.md.
load_descriptions() {
    local doc=$OS_DIR/docs/modules.md line prefix='' text
    # shellcheck disable=SC2016 # backticks are literal: markdown code spans
    local re_section='^## `([^`]*)`' re_item='^- \*\*`([^`]+)`\*\* — (.*)$'
    [[ -f $doc ]] || return 0
    while IFS= read -r line; do
        if [[ $line =~ $re_section ]]; then
            prefix=${BASH_REMATCH[1]}
            continue
        fi
        if [[ $line == '## '* ]]; then
            prefix='-' # "## Top level": flake.nix and friends, not modules
            continue
        fi
        [[ $line =~ $re_item ]] || continue
        text=${BASH_REMATCH[2]//\`/}
        text=${text//\*\*/}
        MOD_DESC[$prefix${BASH_REMATCH[1]}]=$(sed -E 's/\[([^]]*)\]\([^)]*\)/\1/g' <<<"$text")
    done <"$doc"
}

# Every module a machine of this config can have: the OS's, then the
# config repo's own, when it has a modules/ folder (flake.nix's machinesOf
# adds them to the OS's, and disabledModules names both kinds the same
# way).
read_module_lists() {
    parse_imports "$OS_DIR/modules/default.nix" "" "System"
    parse_imports "$OS_DIR/modules/home/default.nix" "home/" "Home (home-manager)"
    load_descriptions
    parse_imports "$CONFIG_DIR/modules/default.nix" "" "This config's own" own
    parse_imports "$CONFIG_DIR/modules/home/default.nix" "home/" "This config's own (home-manager)" own
}

load_modules() {
    local module disabled
    read_module_lists
    ((${#MOD_KEYS[@]})) || die "Found no imports in modules/default.nix."
    # Where the machine is now: everything but its disabledModules.
    disabled=$'\n'$(host_eval 'builtins.concatStringsSep "\n" v.disabledModules')$'\n' ||
        die "Couldn't read disabledModules from hosts/$HOST/variables.nix."
    for module in "${MOD_KEYS[@]}"; do
        if [[ $disabled == *$'\n'"$module"$'\n'* ]]; then MOD_REPO[$module]=0; else MOD_REPO[$module]=1; fi
    done
}

# needs_of MODULE — the module and everything it needs, transitively.
needs_of() {
    local -A seen=()
    local -a todo=("$1")
    local module dep
    while ((${#todo[@]})); do
        module=${todo[-1]}
        unset 'todo[-1]'
        if [[ -n ${seen[$module]-} ]]; then continue; fi
        seen[$module]=1
        printf '%s\n' "$module"
        for dep in ${MODULE_NEEDS[$module]-}; do
            if [[ -n ${MOD_FILE[$dep]-} ]]; then todo+=("$dep"); fi
        done
    done
}

# dependents_of MODULE — the module and everything that needs it,
# transitively.
dependents_of() {
    local -A seen=()
    local -a todo=("$1")
    local module other dep
    while ((${#todo[@]})); do
        module=${todo[-1]}
        unset 'todo[-1]'
        if [[ -n ${seen[$module]-} ]]; then continue; fi
        seen[$module]=1
        printf '%s\n' "$module"
        for other in "${MOD_KEYS[@]}"; do
            for dep in ${MODULE_NEEDS[$other]-}; do
                if [[ $dep == "$module" ]]; then todo+=("$other"); fi
            done
        done
    done
}

# The starting selection: as the config has the machine, plus the required
# modules, minus what can't be installed: the secrets without the age key
# they're encrypted for, or in a config that has none (a new one).
init_selection() {
    local module dep changed=1 why='no age key found'
    if [[ -z $RECIPIENTS ]]; then why='this config has no secrets yet'; fi
    MOD_LOCKED=()
    for module in "${MOD_KEYS[@]}"; do
        MOD_ON[$module]=${MOD_REPO[$module]}
        if is_required "$module"; then MOD_ON[$module]=1; fi
    done
    if [[ -z $AGE_KEY && -n ${MOD_FILE[$SECRETS_MODULE]-} ]]; then
        while IFS= read -r module; do
            MOD_ON[$module]=0
            if [[ $module == "$SECRETS_MODULE" ]]; then
                MOD_LOCKED[$module]=$why
            else
                MOD_LOCKED[$module]="needs $(short "$SECRETS_MODULE")"
            fi
        done < <(dependents_of "$SECRETS_MODULE")
    fi
    # Anything on whose dependency is off (a repo edited by hand) goes off.
    while ((changed)); do
        changed=0
        for module in "${MOD_KEYS[@]}"; do
            if [[ ${MOD_ON[$module]} == 0 ]]; then continue; fi
            for dep in ${MODULE_NEEDS[$module]-}; do
                if [[ -n ${MOD_FILE[$dep]-} && ${MOD_ON[$dep]} == 0 ]]; then MOD_ON[$module]=0 changed=1; fi
            done
        done
    done
}

# switch_module MODULE 0|1 [quiet] — switches it, along with whatever has to
# follow (what it needs, or what needs it).
switch_module() {
    local module=$1 want=$2 quiet=${3-} other blocker='' also=''
    local -a affected=()
    local -A switching=()
    if [[ $want == 1 ]]; then
        mapfile -t affected < <(needs_of "$module")
        # Blame the root cause: the module it needs that's locked, rather
        # than itself (locked only because of that one).
        for other in "${affected[@]}"; do
            if [[ -n ${MOD_LOCKED[$other]-} && ( -z $blocker || $blocker == "$module" ) ]]; then blocker=$other; fi
        done
        if [[ -n $blocker ]]; then
            if [[ -n $quiet ]]; then
                :
            elif [[ $blocker == "$module" ]]; then
                warn "$(short "$module") can't be installed: ${MOD_LOCKED[$module]}."
            else
                warn "$(short "$module") can't be installed: it needs $(short "$blocker") (${MOD_LOCKED[$blocker]})."
            fi
            return 0
        fi
    else
        mapfile -t affected < <(dependents_of "$module")
        for other in "${affected[@]}"; do
            if is_required "$other"; then
                [[ -n $quiet ]] || warn "$(short "$module") can't be left out: $(short "$other") needs it."
                return 0
            fi
        done
    fi
    for other in "${affected[@]}"; do
        if [[ ${MOD_ON[$other]} != "$want" ]]; then
            MOD_ON[$other]=$want
            if [[ $other != "$module" ]]; then switching[$other]=1; fi
        fi
    done
    [[ -z $quiet && ${#switching[@]} -gt 0 ]] || return 0
    for other in "${MOD_KEYS[@]}"; do
        if [[ -n ${switching[$other]-} ]]; then also+="${also:+, }$(short "$other")"; fi
    done
    if [[ $want == 1 && ${#switching[@]} == 1 ]]; then
        info "Also switched on, as $(short "$module") needs it: $also"
    elif [[ $want == 1 ]]; then
        info "Also switched on, as $(short "$module") needs them: $also"
    elif [[ ${#switching[@]} == 1 ]]; then
        info "Also switched off, as it needs $(short "$module"): $also"
    else
        info "Also switched off, as they need $(short "$module"): $also"
    fi
}

# The groups, in file order, that have something to offer (a group of
# required modules only is skipped).
module_groups() {
    local module
    local -A seen=()
    for module in "${MOD_KEYS[@]}"; do
        if is_required "$module" || [[ -n ${seen[${MOD_GROUP[$module]}]-} ]]; then continue; fi
        seen[${MOD_GROUP[$module]}]=1
        printf '%s\n' "${MOD_GROUP[$module]}"
    done
}

show_required() {
    local module width required='' line
    width=$(tput cols 2>/dev/null) || width=100
    for module in "${REQUIRED_MODULES[@]}"; do
        if [[ -n ${MOD_FILE[$module]-} ]]; then required+="${required:+, }$(short "$module")"; fi
    done
    while IFS= read -r line; do
        printf '    %s%s%s\n' "$DIM" "$line" "$RESET"
    done < <(fold -s -w "$((width > 30 ? width - 6 : 74))" <<<"Always installed: $required")
}

# show_modules GROUP TITLE — lists the group's modules, numbered from 1.
show_modules() {
    local group=$1 title=$2 module n=0 box color desc width room
    width=$(tput cols 2>/dev/null) || width=100
    room=$((width - 40))
    printf '\n    %s%s%s\n' "$BOLD" "$title" "$RESET"
    PICK_KEYS=()
    for module in "${MOD_KEYS[@]}"; do
        if is_required "$module" || [[ ${MOD_GROUP[$module]} != "$group" ]]; then continue; fi
        n=$((n + 1))
        PICK_KEYS[n]=$module
        desc=${MOD_DESC[$module]-}
        if [[ -n ${MOD_LOCKED[$module]-} ]]; then
            box='[-]' color=$DIM desc=${MOD_LOCKED[$module]}
        elif [[ ${MOD_ON[$module]} == 1 ]]; then
            box='[x]' color=$GREEN
        else
            box='[ ]' color=$DIM
        fi
        if ((room < 10)); then
            desc=''
        elif ((${#desc} > room)); then
            desc="${desc:0:room-1}…"
        fi
        printf '  %3d %s%s%s %-28s %s%s%s\n' "$n" "$color" "$box" "$RESET" "$(short "$module")" "$DIM" "$desc" "$RESET"
    done
}

toggle_number() {
    local module=${PICK_KEYS[$1]-}
    if [[ -z $module ]]; then
        warn "There's no number $1 in this group."
    elif [[ ${MOD_ON[$module]} == 1 ]]; then
        switch_module "$module" 0
    else
        switch_module "$module" 1
    fi
}

# One group at a time, so the list fits on small screens. Dependencies
# still follow across groups.
pick_modules() {
    step "Modules for $HOST"
    info "One group at a time. Toggle modules by number (\"3 7-9\" works too); a = all in the group, n = none in the group, r = everything as the config has it, b = previous group, Enter = next group."
    printf '\n'
    show_required
    local reply token i g=0 back
    local -a tokens groups
    mapfile -t groups < <(module_groups)
    while ((g < ${#groups[@]})); do
        show_modules "${groups[g]}" "${groups[g]} ($((g + 1))/${#groups[@]})"
        printf '\n'
        read -rp "Toggle: " reply || die "No input, aborting."
        if [[ -z $reply ]]; then
            g=$((g + 1))
            continue
        fi
        read -ra tokens <<<"${reply//,/ }"
        back=0
        for token in "${tokens[@]}"; do
            if [[ $token =~ ^([0-9]+)-([0-9]+)$ ]]; then
                for ((i = 10#${BASH_REMATCH[1]}; i <= 10#${BASH_REMATCH[2]}; i++)); do toggle_number "$i"; done
                continue
            elif [[ $token =~ ^[0-9]+$ ]]; then
                toggle_number "$((10#$token))"
                continue
            fi
            case $token in
                a | all) for i in "${!PICK_KEYS[@]}"; do switch_module "${PICK_KEYS[i]}" 1 quiet; done ;;
                n | none) for i in "${!PICK_KEYS[@]}"; do switch_module "${PICK_KEYS[i]}" 0 quiet; done ;;
                r | reset) init_selection ;;
                b | back) back=1 ;;
                q | quit) die "Aborted; nothing was written." ;;
                *) warn "Not understood: $token" ;;
            esac
        done
        if ((back)); then
            if ((g > 0)); then g=$((g - 1)); else warn "This is the first group."; fi
        fi
    done
}

# The selection an answers file gives: its `modules` are the ones to
# install, of those that can be left out. Everything else goes off, then
# each of those on, with what it needs; one that can't be installed (the
# secrets without the age key, and what needs them) stays off.
given_modules() {
    local module
    ((GIVEN_HAS_MODULES)) || return 0
    for module in "${MOD_KEYS[@]}"; do
        if ! is_required "$module"; then MOD_ON[$module]=0; fi
    done
    # What a required module needs is back on with it.
    for module in "${MOD_KEYS[@]}"; do
        if is_required "$module"; then switch_module "$module" 1 quiet; fi
    done
    while IFS= read -r module; do
        [[ -n $module ]] || continue
        [[ -n ${MOD_FILE[$module]-} ]] || die "--answers: modules has \"$module\", which isn't a module of SuccubiOS or of this config (as in \"gaming/steam.nix\")."
        switch_module "$module" 1 quiet
    done <<<"$GIVEN_MODULES"
}

# The core's modules (installer/core-modules.nix), one a line: what a core
# install puts on the disk. Read as text: the file is a plain list.
core_modules() { grep -v '^[[:space:]]*#' "$OS_DIR/installer/core-modules.nix" | grep -oE '"[^"]+\.nix"' | tr -d '"' || true; }

# The modules switched on that aren't in the core: what the first deploy
# brings, after a core install. Sets DEFERRED, one a line.
DEFERRED=''
find_deferred() {
    local module core
    DEFERRED=''
    core_install || return 0
    core=$'\n'$(core_modules)$'\n'
    for module in "${MOD_KEYS[@]}"; do
        if [[ ${MOD_ON[$module]} == 1 && $core != *$'\n'"$module"$'\n'* ]]; then DEFERRED+=$module$'\n'; fi
    done
}

# Writes the selection into the machine's disabledModules, line by line:
# entries for modules now on are dropped (with the comment lines right
# above them), ones for modules now off are added at the end (with the
# reason, for the ones it can't install). Other comments, and entries for
# files that aren't in the catalog, stay as they are.
apply_modules() {
    local module file off='' known=''
    for module in "${MOD_KEYS[@]}"; do
        known+=$module$'\n'
        if [[ ${MOD_ON[$module]} == 0 ]]; then off+=$module$'\t'${MOD_LOCKED[$module]-}$'\n'; fi
    done
    file=$(host_file)
    OFF=$off KNOWN=$known awk '
        BEGIN {
            n = split(ENVIRON["OFF"], lines, "\n")
            for (i = 1; i <= n; i++) {
                if (lines[i] == "") continue
                split(lines[i], field, "\t")
                order[++count] = field[1]; want[field[1]] = 1; why[field[1]] = field[2]
            }
            n = split(ENVIRON["KNOWN"], lines, "\n")
            for (i = 1; i <= n; i++) if (lines[i] != "") known[lines[i]] = 1
        }
        function keep(module) { return !(module in known) || (module in want) }
        function flush_comments(   i) {
            for (i = 1; i <= held; i++) body[++lines_kept] = comments[i]
            held = 0
        }
        # The rebuilt list: what was kept, the entries still missing, and
        # "[ ];" if that leaves nothing.
        function close_list(   i) {
            for (i = 1; i <= count; i++)
                if (!(order[i] in present))
                    body[++lines_kept] = indent "  \"" order[i] "\"" (why[order[i]] != "" ? "  # " why[order[i]] : "")
            if (lines_kept == 0) { print indent "disabledModules = [ ];"; return }
            print indent "disabledModules = ["
            for (i = 1; i <= lines_kept; i++) print body[i]
            print indent "];"
        }
        state == 0 && /^[[:space:]]*disabledModules = \[/ {
            indent = $0; sub(/[^[:space:]].*$/, "", indent)
            if ($0 !~ /\];[[:space:]]*$/) { state = 1; next }
            # All on one line, e.g. "[ ];".
            rest = $0; sub(/^[^[]*\[/, "", rest); sub(/\];[[:space:]]*$/, "", rest)
            while (match(rest, /"[^"]*"/)) {
                module = substr(rest, RSTART + 1, RLENGTH - 2); rest = substr(rest, RSTART + RLENGTH)
                if (keep(module)) { body[++lines_kept] = indent "  \"" module "\""; present[module] = 1 }
            }
            close_list(); state = 2; next
        }
        state == 1 && /^[[:space:]]*\];/ { flush_comments(); close_list(); state = 2; next }
        # Comments are held until the next line shows whether the entry
        # they describe stays.
        state == 1 && /^[[:space:]]*#/ { comments[++held] = $0; next }
        state == 1 && /^[[:space:]]*"/ {
            module = $0; sub(/^[[:space:]]*"/, "", module); sub(/".*$/, "", module)
            if (keep(module)) { flush_comments(); body[++lines_kept] = $0; present[module] = 1 }
            else held = 0
            next
        }
        state == 1 { flush_comments(); body[++lines_kept] = $0; next }
        { print }
        END { if (state != 2) exit 1 }
    ' "$file" >"$WORK/variables.nix.new" || die "Couldn't find the disabledModules list in hosts/$HOST/variables.nix."
    cat "$WORK/variables.nix.new" >"$file"
}

# The modules left out, and any the machine had left out that are back.
module_changes() {
    local module off='' back=''
    for module in "${MOD_KEYS[@]}"; do
        if [[ ${MOD_ON[$module]} == 0 ]]; then
            off+="${off:+, }$(short "$module")"
        elif [[ ${MOD_REPO[$module]} == 0 ]]; then
            back+="${back:+, }$(short "$module")"
        fi
    done
    if [[ -z $off ]]; then off='none left out'; else off="left out: $off"; fi
    printf '%s%s\n' "$off" "${back:+; back in: $back}"
}

# --- Checks before the wipe ---

# Evaluates the whole system (home-manager included) without building it:
# anything that would make nixos-install fail at evaluation shows up now,
# before the disk is wiped. Also fetches the flake inputs it'll need anyway.
evaluate() {
    step "Evaluating the configuration"
    info "Nothing is written to any disk yet."
    local log=$WORK/eval.log
    fetch_inputs
    # Offline, from the live stick: only the core, which is what's
    # installed now. Evaluating a module can mean downloading (a source
    # fetched from git, say), and the stick only holds what the core
    # takes; the others are evaluated when they're installed, by the
    # first deploy.
    if ((!ONLINE)) && [[ -n $DEFERRED ]]; then
        info "Evaluating the core, the part installed now. The other modules are evaluated when they're"
        info "downloaded, after the first boot: some can't be without a network."
        if with_progress "evaluating the core" "$log" \
            nix eval --no-eval-cache --raw "$CONFIG_DIR#coreSystems.\"$HOST\".drvPath"; then
            ok "It evaluates ($(duration "$ELAPSED"))."
            return 0
        fi
        warn "It doesn't evaluate. The end of the error (all of it: $log):"
        grep -v '^warning:' "$log" | tail -n 30 | sed 's/^/    /' >&2 || true
        return 1
    fi
    info "Evaluating every module (on the desktop, about 15s once the inputs are here; slower machines take longer):"
    if with_progress "evaluating" "$log" \
        nix eval --no-eval-cache --raw "$CONFIG_DIR#nixosConfigurations.\"$HOST\".config.system.build.toplevel.drvPath"; then
        ok "It evaluates ($(duration "$ELAPSED"))."
        # The core that goes on the disk first is a configuration of its
        # own: the same machine with fewer modules.
        if [[ -z $DEFERRED ]]; then return 0; fi
        if with_progress "evaluating the core" "$log" \
            nix eval --no-eval-cache --raw "$CONFIG_DIR#coreSystems.\"$HOST\".drvPath"; then
            ok "So does its core, the part installed before the first boot ($(duration "$ELAPSED"))."
            return 0
        fi
    fi
    warn "It doesn't evaluate. The end of the error (all of it: $log):"
    grep -v '^warning:' "$log" | tail -n 30 | sed 's/^/    /' >&2 || true
    return 1
}

show_summary() {
    local note key=$AGE_KEY_FROM
    if [[ -z $RECIPIENTS ]]; then
        key='not needed'
    elif [[ -z $key ]]; then
        key="none: $(short "$SECRETS_MODULE") and what needs it are left out"
    fi
    step "Summary"
    printf '    %-9s %s\n' \
        Config "$SOURCE_DESC" \
        Machine "$HOST: $(describe_host "$HOST")" \
        User "$USERNAME" \
        Disk "${DISK:-none (dry run)}${DISK:+ ($DISK_DESC${DISK_HEALTH:+, SMART $DISK_HEALTH})}"
    if [[ -n $DISK_ID ]]; then printf '    %-9s → %s\n' "" "$DISK_ID"; fi
    printf '    %-9s %s\n' "Age key" "$key"
    if [[ -n $PERSONAL_FOUND ]]; then printf '    %-9s %s\n' Tokens "$PERSONAL_FOUND, from the stick, for \`secrets init\`"; fi
    printf '    %-9s %s\n' \
        SSH "${SSH_STATUS:-unchanged}" \
        Hardware "$HW_STATUS" \
        Modules "$(module_changes)"
    if [[ -n $DEFERRED ]]; then
        printf '    %-9s %s\n' "Installed" "the core now$(from_stick && echo ', from this stick'); $(grep -c . <<<"$DEFERRED") more modules download after the first login"
    fi
    for note in "${NOTES[@]}"; do warn "$note"; done
}

confirm_wipe() {
    local reply
    printf '\n%s    ################################################################\n' "$RED$BOLD"
    printf '    EVERYTHING ON %s (%s) WILL BE ERASED:\n' "$DISK" "$DISK_DESC"
    printf '    ################################################################%s\n' "$RESET"
    lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINTS "$DISK" | sed 's/^/    /'
    if ((UNATTENDED)); then
        info "As the answers file says: no more questions."
        return 0
    fi
    info "Right after this, disko asks for the LUKS passphrase (twice): you'll type it on every boot."
    info "Nothing else needs you until the end."
    reply=$(ask "Type YES to wipe the disk and install")
    [[ $reply == YES ]] || die "Aborted; nothing was written."
}

# --- Installing ---

# disko mounts the new system at TARGET, so whatever is there has to go,
# e.g. the stick, mounted by hand to get at this script. Lazily if it's busy
# (a shell sitting in it): the config is already in RAM.
free_install_root() {
    local target swap
    while IFS= read -r swap; do
        swapoff "$swap" 2>/dev/null || true
    done < <(awk -v target="$TARGET/" 'NR > 1 && index($1, target) == 1 { print $1 }' /proc/swaps)
    while IFS= read -r target; do
        target=$(unescape "$target")
        info "Unmounting $target"
        umount "$target" 2>/dev/null || umount -l "$target" || die "Couldn't unmount $target."
    done < <(findmnt -rn -o TARGET | grep -E "^$TARGET(/|\$)" | sort -r)
}

# Free space in the live ISO's Nix store (a RAM disk there), in MiB.
store_free_mib() { df -Pm /nix/store 2>/dev/null | awk 'NR == 2 { print $4 }'; }

# disko asks for the passphrase twice, on its standard input: unattended,
# that's where the answers file's goes.
disko_once() {
    # shellcheck disable=SC2054 # "destroy,format,mount" is one argument
    local -a disko=(nix run "$OS_FLAKE#disko" -- --mode destroy,format,mount --yes-wipe-all-disks
        --root-mountpoint "$TARGET" --flake "$CONFIG_DIR#$HOST")
    if ((UNATTENDED)); then
        printf '%s\n%s\n' "${GIVEN[luksPassphrase]}" "${GIVEN[luksPassphrase]}" | "${disko[@]}"
    else
        "${disko[@]}"
    fi
}

run_disko() {
    local free
    step "Partitioning, encrypting and mounting $DISK (disko)"
    # disko as the OS's flake builds it (its `disko` package): the version
    # its flake.lock pins, same as its NixOS module in the machine, and
    # built from the OS's nixpkgs — on the installer ISO, already there,
    # so nothing is downloaded into the ISO's RAM.
    # --yes-wipe-all-disks: the wipe was just confirmed above.
    until disko_once; do
        free=$(store_free_mib)
        if [[ -n $free ]] && ((free < 200)); then
            die "disko failed: the live ISO's Nix store is out of space (${free} MiB left; it lives in RAM). $DISK wasn't touched if this happened while fetching disko. Boot the SuccubiOS installer ISO (prepare-usb.sh), which has disko and its tools built in, or a machine with more RAM."
        fi
        ((!UNATTENDED)) || die "disko failed; $DISK may be partly wiped. Running the install again starts over."
        warn "disko failed. (A mistyped passphrase confirmation stops it too.)"
        confirm "Run it again?" y || die "Stopped after disko failed; $DISK may be partly wiped. Running this script again starts over."
    done
}

# --- nixos-install: what it printed is kept, and what broke is dealt with ---

# Where every nixos-install attempt's output goes: the new disk, so it's
# also there after the reboot (/var/log/fresh-install on the new system).
install_logs() { printf '%s\n' "${TARGET:?}/var/log/fresh-install"; }

# Runs a command with everything it prints also written to a file.
# `script` gives the command a terminal of its own, so Nix still draws its
# status line, and Ctrl+C still stops the command and not this script.
# Where there's no `script`, the command just runs.
run_logged() {
    local log=$1
    shift
    if ((UNATTENDED)); then
        # Nobody at a terminal: plain lines, which whatever runs this can
        # read as they come, with a count after each package that lands
        # (progress_lines).
        "$@" 2>&1 | tee "$log" | progress_lines
    elif command -v script >/dev/null; then
        SHELL=$BASH script -qefc "$(printf '%q ' "$@")" "$log"
    else
        "$@"
    fi
}

# Passes its input on, adding a line "@@progress N" after each store path
# copied or built, N being how many so far: the install window's progress
# bar counts them against how many a core system has, which the live
# stick's mark says (installer/live.nix) and goes first, as "@@total N".
# The count starts at what the new disk already holds: an attempt after
# one that stopped carries on from where that one got to, on the bar too.
progress_lines() {
    local line n total=''
    n=$(already_copied)
    if [[ -r $STICK_MARK ]]; then read -r total <"$STICK_MARK" || true; fi
    if [[ $total =~ ^[0-9]+$ ]]; then printf '@@total %d\n' "$total"; fi
    if ((n > 0)); then printf '@@progress %d\n' "$n"; fi
    while IFS= read -r line; do
        printf '%s\n' "$line"
        if [[ $line == "copying path "* || $line == "building '"* ]]; then
            n=$((n + 1))
            printf '@@progress %d\n' "$n"
        fi
    done
}

# How many store paths the new disk has (derivations aside: they're what
# gets built, not what's counted).
already_copied() {
    local paths
    paths=$(find "$TARGET/nix/store" -mindepth 1 -maxdepth 1 ! -name '*.drv' ! -name '.links' 2>/dev/null) || true
    grep -c . <<<"$paths" || true
}

# That recording as plain text: no colours, and no status line (Nix
# redraws it several times a second: an hour of those is most of the file).
tidy_log() {
    sed -e 's/\x1b\[[0-9;?]*[A-Za-z]//g' -e 's/\r$//' "$1" | tr '\r' '\n' \
        | grep -avE '^[[:space:]]*$|^\[[0-9.]+[/ ][^]]*(built|copied|DL)[^]]*\]|^Script (started|done) on ' || true
}

# The first error in an attempt's log, with what Nix printed under it: the
# end of the failed build's own output. On screen it's pushed out of view
# by the errors that follow, one for every package that needed that one.
first_error() { awk '/^error:/ { if (seen++) exit } seen { print; if (++n == 45) exit }' "$1"; }

# What the kernel logged as an error from a moment on (seconds since 1970):
# a build killed for lack of memory, a disk or filesystem error.
kernel_errors() { journalctl -k -q --no-pager -o cat -p err --since "@$1" 2>/dev/null || true; }

# The boot partition as disko mounted it, to check it and, if it comes to
# that, make it again: its device and its mount options. Empty for a
# layout without a FAT partition at /boot, which turns all of this off.
BOOT_DEV='' BOOT_OPTS=''
BOOT_DAMAGE='' # how it was found damaged, in words

remember_boot_partition() {
    BOOT_DEV='' BOOT_OPTS=''
    [[ $(findmnt -nro FSTYPE -M "$TARGET/boot" 2>/dev/null) == vfat ]] || return 0
    BOOT_DEV=$(findmnt -nro SOURCE -M "$TARGET/boot")
    BOOT_OPTS=$(findmnt -nro OPTIONS -M "$TARGET/boot" | tr ',' '\n' | grep -vxE 'r[ow]' | paste -sd, || true)
    BOOT_OPTS=rw${BOOT_OPTS:+,$BOOT_OPTS}
}

mount_boot_partition() {
    mount -t vfat -o "$BOOT_OPTS" "$BOOT_DEV" "$TARGET/boot" \
        || die "Couldn't mount the boot partition again. By hand: mount $BOOT_DEV $TARGET/boot — then: sudo fresh-install --resume"
}

# Whether the boot partition's filesystem is damaged; BOOT_DAMAGE says how.
# The kernel's FAT driver makes a filesystem read-only the moment it finds
# damage in it (and installing the boot loader then fails): that's the
# sign. With `deep`, fsck also reads through all of it, unmounted for
# that: after an install that reported nothing, for damage nothing has run
# into yet — it would show up as a machine that doesn't start.
boot_partition_damaged() {
    local out status=0
    [[ -n $BOOT_DEV ]] && mountpoint -q "$TARGET/boot" || return 1
    if [[ ,$(findmnt -nro FS-OPTIONS -M "$TARGET/boot"), == *,ro,* ]]; then
        BOOT_DAMAGE="the kernel found it damaged and made it read-only"
        return 0
    fi
    [[ ${1-} == deep ]] && command -v fsck.vfat >/dev/null || return 1
    sync
    umount "$TARGET/boot" 2>/dev/null || return 1
    out=$(fsck.vfat -n "$BOOT_DEV" 2>&1) || status=$?
    mount_boot_partition
    # 1: errors in the filesystem. Anything else it couldn't check.
    ((status == 1)) || return 1
    printf '%s\n' "$out" >>"$(install_logs)/boot-partition-fsck.log"
    BOOT_DAMAGE="fsck found errors in it"
    return 0
}

# Makes the boot partition's filesystem again, empty, mounted as it was.
# Nothing is lost: all that's ever on it is what nixos-install's last step
# writes (the boot loader, kernels and initrds), and that step runs again.
rebuild_boot_partition() {
    local by_hand="By hand: umount $TARGET/boot; mkfs.vfat -F 32 $BOOT_DEV; mount $BOOT_DEV $TARGET/boot — then: sudo fresh-install --resume"
    if mountpoint -q "$TARGET/boot"; then
        umount "$TARGET/boot" || die "Couldn't unmount the damaged boot partition. $by_hand"
    fi
    mkfs.vfat -F 32 "$BOOT_DEV" >/dev/null || die "Couldn't make the boot partition's filesystem again. $by_hand"
    mount_boot_partition
    printf '%s: %s; made again\n' "$(date '+%F %T')" "$BOOT_DAMAGE" >>"$(install_logs)/boot-partition-rebuilt"
}

# A core install's two steps, as a script of their own so their output can
# be recorded like nixos-install's (run_logged): the machine's core system
# built straight into the new disk's store, then nixos-install putting
# that system in place (the boot loader, the first generation).
#
# The build is what nixos-install does with --flake, for another output of
# the flake: evaluated in the live system's store, built in the new
# disk's, taking everything the live system already has from it (`auto`
# as a substituter). From the live stick that's all of it, and what's
# built is the machine's own small pieces. Their temporary files go to the
# new disk, not the live system's RAM.
#
# Four settings make "taking it from the live system" true, and each was
# found by an install that built a whole toolchain from source instead:
#   - always-allow-substitutes: the many small derivations marked as not
#     worth fetching (units, generated files) are copied too. Left alone,
#     Nix builds each one again, and to do that wants their build tools.
#   - substitute: the `nix` command turns substitution off altogether when
#     the machine has no network, which here is the very case that needs it.
#   - require-sigs off: the evaluation happens in the live system's store,
#     and what it writes there (the derivations, and the files they take
#     from the config and the OS) is signed by nobody. Copying those to the new disk is
#     this same machine handing itself its own files; with the check on,
#     Nix refuses them ("lacks a signature by a trusted key").
#   - substituters, offline, is the live system alone: no binary cache is
#     asked, instead of each lookup waiting to time out. (Emptying the list
#     after adding to it would empty it of the live system as well.)
#
# Arguments: the new system's root, what to build, --max-jobs, --cores,
# and whether the machine is online (0 or 1).
core_installer() {
    local script=$WORK/install-core.sh
    cat >"$script" <<'CORE'
set -euo pipefail
target=$1 installable=$2 jobs=$3 cores=$4 online=$5
builds=$target/nix/var/nix/builds
mkdir -p "$builds"
chmod 700 "$builds"
args=(--eval-store auto --store "$target" --fallback
    --option substitute true --option always-allow-substitutes true --option require-sigs false
    --option build-dir "$builds" --no-link --print-out-paths --max-jobs "$jobs" --cores "$cores")
if [[ $online == 0 ]]; then
    args+=(--option substituters 'auto?trusted=1')
else
    args+=(--extra-substituters 'auto?trusted=1')
fi
system=$(nix build "${args[@]}" "$installable")
[[ $system == /nix/store/* ]] || { echo "error: the build gave no system" >&2; exit 1; }
echo "The core system: $system"
exec nixos-install --system "$system" --root "$target" --no-root-passwd --no-channel-copy
CORE
    printf '%s\n' "$script"
}

install_nixos() {
    local ram_gib cpus jobs=auto cores=0 tmp=${TARGET:?}/var/tmp/fresh-install
    local logs attempt log since status kernel damaged rebuilt=0 retried=0
    logs=$(install_logs)
    step "Installing SuccubiOS"
    # What it installs: the flake, built here, or the system another
    # machine built (no evaluation and nothing to build, then), or the
    # machine's core (install_core).
    local run=(nixos-install --flake "$CONFIG_DIR#$HOST")
    if ((ELSEWHERE)); then
        wait_for_system
        run=(nixos-install --system "$SYSTEM")
        info "Putting it in place: the boot loader and the first generation. A minute or two."
    elif core_install; then
        run=(install_core)
        if from_stick; then
            info "The core of the system (the desktop itself) is copied from this stick: a few minutes,"
            info "and no internet needed. Only what's particular to this machine is built, which is quick."
        else
            info "The core of the system (the desktop itself) is downloaded and installed now, a few GiB,"
            info "with a few packages built from source (the caelestia shell, quickshell)."
        fi
        if [[ -n $DEFERRED ]]; then
            info "The rest ($(grep -c . <<<"$DEFERRED") modules) is downloaded after the first login, by itself."
        fi
    else
        info "It downloads several GiB and builds a few packages from source (the caelestia shell,"
        info "quickshell, Millennium, ...): on a laptop, allow an hour or more. Nix's status line"
        info "below moves as it goes; for a closer look, Alt+F2 opens another console"
        info "(top, free -h, df -h $TARGET). Ctrl+C stops it and offers to try again, keeping what's done."
    fi

    # Each parallel compile wants RAM, and the live ISO has nothing else:
    # below 16 GB, fewer at once (a 7.6 GB laptop gets one build of up to 4
    # threads) instead of the default of one per CPU, which can push it into
    # swapping for hours. Their temporary files go to the new disk, not RAM
    # (nixos-install's own default too, unless TMPDIR is already set).
    ram_gib=$(($(awk '/^MemTotal:/ { print $2 }' /proc/meminfo) / 1048576))
    cpus=$(nproc)
    if ((ram_gib < 16)); then
        jobs=$((ram_gib / 4 > 0 ? ram_gib / 4 : 1))
        cores=$((cpus < 4 ? cpus : 4))
        info "With ${ram_gib} GB of RAM: $jobs build(s) at a time, $cores thread(s) each."
    fi
    mkdir -p "$tmp" "$logs"
    # Numbered on from a stopped install's (--resume).
    attempt=$(find "$logs" -maxdepth 1 -name 'nixos-install-*.log' | wc -l)
    if [[ -z $BOOT_DEV ]]; then remember_boot_partition; fi
    if [[ -n $BOOT_DEV ]] && ! mountpoint -q "$TARGET/boot"; then mount_boot_partition; fi

    # Ctrl+C stops nixos-install, not this script: the loop then asks.
    trap ':' INT
    while :; do
        attempt=$((attempt + 1))
        log=$logs/nixos-install-$attempt.log
        since=$(date +%s)
        status=0
        # --no-root-passwd: both passwords are set right after, from the
        # hashes asked for up front. --no-channel-copy: a flake system has
        # no use for the ISO's channel.
        if [[ ${run[0]} == install_core ]]; then
            run_logged "$log.raw" env TMPDIR="$tmp" bash "$(core_installer)" "$TARGET" "$CONFIG_DIR#coreSystems.\"$HOST\"" \
                "$jobs" "$cores" "$ONLINE" || status=$?
        else
            run_logged "$log.raw" env TMPDIR="$tmp" "${run[@]}" --root "$TARGET" \
                --no-root-passwd --no-channel-copy --max-jobs "$jobs" --cores "$cores" || status=$?
        fi
        if [[ -f $log.raw ]]; then
            tidy_log "$log.raw" >"$log"
            rm -f "$log.raw"
        fi
        kernel=$(kernel_errors "$since")
        if [[ -n $kernel ]]; then printf '%s\n' "$kernel" >"$logs/kernel-$attempt.log"; fi

        damaged=0
        if ((status == 0)); then
            # Done, unless the boot partition it just wrote doesn't hold up.
            boot_partition_damaged deep || break
            damaged=1
            warn "nixos-install finished, but the boot partition isn't sound ($BOOT_DAMAGE): the machine might not start from it."
        else
            warn "nixos-install stopped or failed."
            if [[ -s $log ]]; then
                if grep -aq '^error:' "$log"; then
                    info "The first error (the ones after it on screen are what needed this to build):"
                    first_error "$log" | sed 's/^/      /'
                fi
                info "All of this attempt's output: $log"
            fi
            if [[ -n $kernel ]]; then
                info "The kernel reported, meanwhile:"
                tail -n 8 <<<"$kernel" | sed 's/^/      /'
            fi
            if boot_partition_damaged; then
                damaged=1
                warn "The boot partition's filesystem broke ($BOOT_DAMAGE), so the boot loader couldn't be installed."
            fi
        fi

        if ((damaged)); then
            rebuilt=$((rebuilt + 1))
            # Once, without asking. Again is for someone to see: a healthy
            # machine doesn't do this.
            if ((rebuilt == 1)) || confirm "That's the boot partition damaged $rebuilt times. Make it again and retry?" y; then
                rebuild_boot_partition
                ok "Made the boot partition's filesystem again; nothing else is redone. Trying again."
                continue
            fi
            # Declined. After an install that otherwise finished, it stands;
            # after one that failed, what's next is theirs to say too.
            if ((status == 0)); then
                warn "Left as it is."
                break
            fi
            retried=1
        fi

        if grep -qi 'out of memory' <<<"$kernel"; then
            jobs=1
            cores=$((cores == 0 ? cpus : cores))
            cores=$((cores > 1 ? cores / 2 : 1))
            warn "A build was killed for lack of memory. From here on: one build at a time, $cores thread(s)."
        fi
        # The first failure retries by itself: most are a download that
        # stalled or a build that ran out of memory, and nobody has to be
        # watching for those. Not after Ctrl+C (130), which is someone
        # wanting it stopped.
        if ((status != 130 && retried == 0)); then
            retried=1
            info "Trying again once by itself; it keeps what's already downloaded and built."
            continue
        fi
        if ((UNATTENDED)) || ! confirm "Try again? It keeps what's already downloaded and built." y; then
            trap 'exit 130' INT
            # For the install window: its "Try again" is --resume.
            if ((UNATTENDED)); then printf '@@resumable\n'; fi
            die "Stopped. The new system stays mounted at $TARGET: \`sudo fresh-install --resume\` carries on from here (until the live system reboots)."
        fi
    done
    trap 'exit 130' INT
    rm -rf "$tmp"
}

# What the steps after disko need, so `--resume` can carry on from
# nixos-install within the same live session: no questions, no wipe. Kept
# in RAM with the rest of the work files, root-only (the password hashes).
save_state() {
    local name
    (
        umask 077
        for name in HOST USERNAME DISK DISK_ID AGE_KEY AGE_KEY_FROM USER_HASH ROOT_HASH RECIPIENTS SRC_COPY CONFIG_DIR OS_DIR OS_FLAKE NEW_CONFIG LOCK_PINNED PERSONAL_DIR PERSONAL_FOUND BOOT_DEV BOOT_OPTS ELSEWHERE FULL ONLINE DEFERRED; do
            printf '%s=%q\n' "$name" "${!name-}"
        done >"$WORK/state"
    )
}

resume() {
    [[ -f $WORK/state ]] || die "Nothing to resume: no install got past partitioning in this live session (its state lives in RAM, so not across a reboot)."
    # --build-elsewhere can also be added to an install that began without.
    local elsewhere=$ELSEWHERE full=$FULL online=$ONLINE
    # shellcheck source=/dev/null
    source "$WORK/state"
    if ((elsewhere)); then ELSEWHERE=1; fi
    # --full too, for a core install that stopped; and the network is as
    # it is now, not as it was.
    if ((full)); then FULL=1; fi
    ONLINE=$online
    mountpoint -q "$TARGET" || die "$TARGET isn't mounted anymore, so there's nothing to resume; run fresh-install from the start."
    [[ -d $CONFIG_DIR ]] || die "$CONFIG_DIR is gone; run fresh-install from the start."
    step "Resuming the install of $HOST on $DISK"
    install_nixos
    set_passwords
    place_config
    carry_personal_secrets
    carry_network_connections
    set_next_boot
    finish
}

set_passwords() {
    step "Setting the passwords"
    if printf '%s:%s\nroot:%s\n' "$USERNAME" "$USER_HASH" "$ROOT_HASH" | chpasswd --root "$TARGET" --encrypted; then
        ok "Set for $USERNAME and root."
        return 0
    fi
    ((!UNATTENDED)) || die "Couldn't set the passwords in the new system. It's installed, and mounted at $TARGET: nixos-enter --root $TARGET -c 'passwd $USERNAME' sets one by hand."
    warn "Couldn't set them from here; type them again:"
    until nixos-enter --root "$TARGET" -c "passwd $USERNAME"; do :; done
    until nixos-enter --root "$TARGET" -c "passwd root"; do :; done
}

place_config() {
    step "Putting the config in place"
    local home=$TARGET/home/$USERNAME repo owner dir rev='' changes
    repo=$home/.succubi-os
    owner=$(awk -F: -v user="$USERNAME" '$1 == user { print $3 ":" $4 }' "$TARGET/etc/passwd")
    if [[ -z $owner ]]; then
        warn "No user $USERNAME in the new system, so no ~/.succubi-os."
        return 0
    fi
    if [[ ! -d $home ]]; then install -d -m 700 -o "${owner%:*}" -g "${owner#*:}" "$home"; fi
    mkdir -p "$repo"
    cp -a "$SRC_COPY"/. "$repo"/
    cp -a "$CONFIG_DIR"/. "$repo"/
    # flake.lock in the copy that was built is the one that pins the OS
    # this install put on the disk (build_lock). A config that came with a
    # lock of its own keeps that one: which commit of the OS its machines
    # run is its owner's choice, and the first deploy follows it. A new
    # config starts from the lock it was built with, so its first deploy
    # goes on from this very system instead of downloading another;
    # unless that lock only makes sense on this stick (LOCK_PINNED), and
    # then the first deploy writes one, for GitHub's latest.
    if [[ -f $SRC_COPY/flake.lock ]]; then
        cp -a "$SRC_COPY/flake.lock" "$repo/flake.lock"
    elif ((!LOCK_PINNED)); then
        rm -f "$repo/flake.lock"
    fi
    # `deploy` builds what git has (docs/deploying.md), and a file git has
    # never heard of is left out: a new machine's hosts/<name>/ folder,
    # which this script has just written, would make the first deploy fail
    # for not finding the machine. In a repo that came with its history
    # they're marked as "to be added" (-N), nothing more: they still show
    # as changes in `git status` and `git diff`, for its owner to commit.
    # A new config becomes a repo here, with one commit: the machine as
    # installed. Before the chown, which hands git's own files over too.
    # On an ISO without git it's fetched (run_git), and without the
    # internet either, the warnings below say what to do by hand.
    local -a as_root=(-c safe.directory='*' -C "$repo")
    if [[ -e $repo/.git ]]; then
        local entry
        local -a tracked=('*.nix')
        for entry in flake.lock user.json modules hosts secrets; do
            if [[ -e $repo/$entry ]]; then tracked+=("$entry"); fi
        done
        run_git "${as_root[@]}" add -N -- "${tracked[@]}" 2>/dev/null \
            || warn "Couldn't tell git about the new files in ~/.succubi-os; \`git add\` them there before the first \`deploy\`."
    elif ((NEW_CONFIG)); then
        # In the name deploy-from-bar commits under, when git has been
        # told no other (modules/system/nix.nix).
        { run_git "${as_root[@]}" init --quiet --initial-branch=main \
            && run_git "${as_root[@]}" add -A \
            && run_git "${as_root[@]}" -c user.name=SuccubiOS -c user.email=succubios@localhost \
                commit --quiet -m "$HOST, as installed"; } >/dev/null 2>&1 \
            || warn "Couldn't make ~/.succubi-os a git repo; in it, before the first \`deploy\`: git init -b main && git add -A && git commit -m \"$HOST, as installed\""
    fi
    # The commit the machine was installed from, for its checks for updates
    # (succubi-updates, modules/system/nix.nix): the system was built from
    # a copy without .git (copy_source), so it doesn't know its config's
    # commit (`nixos-version --configuration-revision` says "unknown").
    # With -dirty when what was built has changes that aren't committed
    # (a new machine in a config that came with its history), as `deploy`
    # writes it.
    if [[ -e $repo/.git ]]; then
        rev=$(run_git "${as_root[@]}" rev-parse --verify --quiet 'HEAD^{commit}' 2>/dev/null) || rev=''
        changes=$(run_git "${as_root[@]}" status --porcelain --untracked-files=no 2>/dev/null) || changes=''
    fi
    chown -R "$owner" "$repo"
    if [[ $rev =~ ^[0-9a-f]{40}$ ]]; then
        for dir in "$home/.local" "$home/.local/state" "$home/.local/state/succubi-updates"; do
            [[ -d $dir ]] || install -d -m 755 -o "${owner%:*}" -g "${owner#*:}" "$dir"
        done
        echo "$rev${changes:+-dirty}" >"$home/.local/state/succubi-updates/deployed"
        chown "$owner" "$home/.local/state/succubi-updates/deployed"
    fi
    if ((NEW_CONFIG)); then
        ok "/home/$USERNAME/.succubi-os: this machine's config, a new git repo. The settings window and \`deploy\` work from it."
    elif [[ -e $SRC_COPY/.git ]]; then
        ok "/home/$USERNAME/.succubi-os: the config with its history; \`git status\` and \`git diff\` there show what this script changed."
    elif [[ -n ${NO_HISTORY-} ]]; then
        ok "/home/$USERNAME/.succubi-os: the config as installed, without git history (the copy's .git pointed at a repo outside it)."
    else
        ok "/home/$USERNAME/.succubi-os: the config as installed (the copy had no .git)."
    fi
}

# NetworkManager connections made in the ISO (the Wi-Fi joined above, say),
# so the new system is online from the first boot.
carry_network_connections() {
    local -a connections=(/etc/NetworkManager/system-connections/*.nmconnection) names
    ((${#connections[@]})) || return 0
    install -d -m 700 "$TARGET/etc/NetworkManager/system-connections"
    install -m 600 "${connections[@]}" "$TARGET/etc/NetworkManager/system-connections/"
    names=("${connections[@]##*/}")
    ok "Carried over network connections: ${names[*]%.nmconnection}"
}

# Makes the new install's boot entry the next boot (UEFI BootNext), so the
# reboot doesn't land in the ISO again if the stick is still in.
set_next_boot() {
    local esp partuuid entry
    command -v efibootmgr >/dev/null || return 0
    esp=$(findmnt -nro SOURCE "$TARGET/boot" 2>/dev/null) || return 0
    partuuid=$(lsblk -no PARTUUID "$esp" 2>/dev/null) || return 0
    [[ -n $partuuid ]] || return 0
    entry=$(efibootmgr -v 2>/dev/null | grep -i -- "$partuuid" | grep -oE '^Boot[0-9A-Fa-f]{4}' | head -n 1) || true
    [[ -n $entry ]] || return 0
    if efibootmgr -q -n "${entry#Boot}" 2>/dev/null; then ok "The next boot goes to the new install."; fi
}

unmount_install() {
    local crypt
    sync
    awk -v target="$TARGET/" 'NR > 1 && index($1, target) == 1 { print $1 }' /proc/swaps | while IFS= read -r swap; do swapoff "$swap" || true; done
    umount -R "$TARGET" 2>/dev/null || true
    lsblk -nrpo NAME,TYPE "$DISK" | awk '$2 == "crypt" { print $1 }' | while IFS= read -r crypt; do
        cryptsetup close "$crypt" 2>/dev/null || true
    done
}

# What went wrong on the way, said once more at the end, where it's read.
install_trouble() {
    local logs tries rebuilds
    logs=$(install_logs)
    [[ -d $logs ]] || return 0
    tries=$(find "$logs" -maxdepth 1 -name 'nixos-install-*.log' | wc -l)
    if ((tries > 1)); then
        info "nixos-install took $tries tries. What each printed is kept in /var/log/fresh-install on the new system."
    fi
    if [[ -f $logs/boot-partition-rebuilt ]]; then
        rebuilds=$(wc -l <"$logs/boot-partition-rebuilt")
        warn "The boot partition's filesystem was damaged during the install ($rebuilds time(s)) and made again. The install is complete, but a healthy machine doesn't do that: test its memory before relying on it (boot this stick again and pick Memtest86+ in its menu; a few hours, or overnight)."
    fi
}

finish() {
    step "Installed"
    rm -f "$WORK/age-key.txt"
    if [[ -z $AGE_KEY && -n $RECIPIENTS ]]; then
        warn "Without the age key, $(short "$SECRETS_MODULE") and what needs it were left out; docs/installing.md has how to add them back."
    fi
    if [[ -n $DEFERRED ]]; then
        info "What's on the disk is the core. After the first login, once the machine is online,"
        info "the rest downloads by itself ($(grep -c . <<<"$DEFERRED") modules); the bar's update icon shows it."
    fi
    info "Still to do after the first boot (docs/installing.md): put back what was kept"
    info "from the old system (its /home, mostly); then docs/manual-setup.md."
    install_trouble
    if [[ -n $PERSONAL_FOUND ]]; then
        warn "The stick still holds the tokens ($PERSONAL_FOUND) in plain text, in personal-secrets/. Once \`secrets init\` has taken them in on the new system, empty those files."
    fi
    if ((UNATTENDED)) && [[ ${GIVEN[reboot]-} != true ]]; then
        # Whoever ran this reboots when they're ready: the disk is let go
        # of, so that's all there is left to do.
        unmount_install
        ok "Ready: the new system starts at the next boot."
        return 0
    fi
    if confirm "Reboot now?" y; then
        unmount_install
        info "Take the USB stick(s) out once the screen goes dark."
        reboot
    else
        info "Not rebooting. The new system is still mounted at $TARGET (nixos-enter --root $TARGET to look around)."
    fi
}

# --- What an install would choose from (--describe) ---

# Prints, as one JSON object, everything the questions above are about, and
# installs nothing: the config repo found, or that a new one would be
# made, its machines (each with who uses it, its keyboard and the modules
# it leaves out), the machine a new one starts from when it's no copy of
# those (`standard`, the OS's hosts/example), the OS's modules, this
# machine's hardware and disks, and whether the age key is here. The
# live stick's install window (installer/wizard) shows its pages from it,
# then runs the install with --answers. What the steps say on the way
# goes to stderr; only the JSON is on stdout.
#
# ageKeyFrom is where the key was found, as the steps say it ('/dev/sdb3
# "NIXCFG" → /succubi-os/key.txt'): words for a person, and no file's
# path. It isn't --answers' ageKey, and nothing has to hand it back: the
# install looks for the key again, the same way, and finds the same one.
describe() {
    local name host row disk size model tran hotplug mounts module dep bytes
    local all_hosts='[]' all_disks='[]' all_modules='[]' locked='[]' best='' best_score=-1 score facts standard
    # What a machine says about itself.
    local about='builtins.toJSON { inherit (v) isLaptop cpu gpus username userDescription timeZone defaultLocale disk disabledModules consoleKeyMap keyboardLayout keyboardVariant keyboardModel sshAuthorizedKeys; }'
    command -v jq >/dev/null || die "--describe needs jq, which this system doesn't have (the SuccubiOS ISOs do)."
    exec 3>&1 >&2

    local uefi=false online=false
    if [[ -d /sys/firmware/efi ]]; then uefi=true; fi
    if online; then online=true; else ONLINE=0; fi

    find_os
    find_repo
    copy_source
    detect_hardware
    while IFS= read -r name; do
        HOST=$name
        facts=$(host_eval "$about") || {
            warn "hosts/$name/variables.nix doesn't evaluate: left out."
            continue
        }
        score=$(host_score "$name")
        if ((score > best_score)); then best=$name best_score=$score; fi
        all_hosts=$(jq -c --arg name "$name" --arg description "$(describe_host "$name")" --argjson score "$score" --argjson facts "$facts" \
            '. + [{ name: $name, description: $description, score: $score } + $facts]' <<<"$all_hosts")
    done < <(list_hosts)
    standard=$(vars_eval "$OS_DIR/hosts/example" "$about") || die "The OS's hosts/example/variables.nix doesn't evaluate."

    # Which modules can't be installed here (the secrets without the age
    # key), from a machine's point of view: any, the rule is the same.
    HOST=$best
    find_age_key
    find_personal_secrets
    unmount_scans
    read_module_lists
    local core
    core=$'\n'$(core_modules)$'\n'
    for module in "${MOD_KEYS[@]}"; do
        dep=$(tr ' ' '\n' <<<"${MODULE_NEEDS[$module]-}" | jq -Rnc '[inputs | select(. != "")]')
        all_modules=$(jq -c --arg key "$module" --arg group "${MOD_GROUP[$module]}" --arg description "${MOD_DESC[$module]-}" \
            --argjson needs "$dep" --argjson required "$(is_required "$module" && echo true || echo false)" \
            --argjson core "$([[ $core == *$'\n'"$module"$'\n'* ]] && echo true || echo false)" \
            '. + [{ key: $key, group: $group, description: $description, needs: $needs, required: $required, core: $core }]' <<<"$all_modules")
    done
    if [[ -z $AGE_KEY && -n ${MOD_FILE[$SECRETS_MODULE]-} ]]; then
        locked=$(dependents_of "$SECRETS_MODULE" | jq -Rnc '[inputs]')
    fi

    scan_disks
    for row in "${DISK_ROWS[@]}"; do
        IFS=$SEP read -r disk size model tran hotplug mounts <<<"$row"
        bytes=$(lsblk -dnbo SIZE "$disk" 2>/dev/null) || bytes=0
        all_disks=$(jq -c --arg device "$disk" --arg size "$size" --arg model "$model" --arg transport "$tran" \
            --arg inUse "$mounts" --arg contents "$(disk_contents "$disk")" --arg health "$(disk_health "$disk")" \
            --argjson bytes "${bytes:-0}" --argjson removable "$([[ $tran == usb || $hotplug == 1 ]] && echo true || echo false)" \
            --argjson holdsConfig "$([[ $disk == "$SOURCE_DISK" ]] && echo true || echo false)" \
            '. + [{ device: $device, size: $size, bytes: $bytes, model: $model, transport: $transport, removable: $removable,
                    inUse: $inUse, contents: $contents, health: $health, holdsConfig: $holdsConfig }]' <<<"$all_disks")
    done

    local gpus buses='{}' vendor
    gpus=$(tr ' ' '\n' <<<"$DETECTED_GPUS" | jq -Rnc '[inputs | select(. != "")]')
    for vendor in "${!DETECTED_BUS_IDS[@]}"; do
        buses=$(jq -c --arg vendor "$vendor" --arg id "${DETECTED_BUS_IDS[$vendor]}" '.[$vendor] = $id' <<<"$buses")
    done
    jq -n --arg source "$SOURCE_DESC" --arg sourceDetails "$( ((NEW_CONFIG)) || describe_repo "$SOURCE_DIR")" \
        --argjson newConfig "$( ((NEW_CONFIG)) && echo true || echo false)" --argjson standard "$standard" \
        --argjson uefi "$uefi" --argjson online "$online" \
        --argjson stick "$([[ -e $STICK_MARK ]] && echo true || echo false)" \
        --argjson coreInstall "$(core_install && echo true || echo false)" \
        --argjson ramMib "$(awk '/^MemTotal:/ { print int($2 / 1024) }' /proc/meminfo)" \
        --argjson laptop "$( ((DETECTED_LAPTOP)) && echo true || echo false)" \
        --arg cpu "$DETECTED_CPU" --argjson gpus "$gpus" --argjson gpuBusIds "$buses" --arg maker "$DETECTED_MAKER" \
        --arg suggested "$best" --argjson hosts "$all_hosts" --argjson modules "$all_modules" --argjson locked "$locked" \
        --argjson disks "$all_disks" \
        --argjson needsAgeKey "$([[ -n $RECIPIENTS ]] && echo true || echo false)" --arg ageKeyFrom "$AGE_KEY_FROM" \
        --arg tokens "$PERSONAL_FOUND" \
        --argjson timeZones "$(zones | jq -Rnc '[inputs]')" --argjson locales "$(locales | jq -Rnc '[inputs]')" \
        '{ source: $source, sourceDetails: $sourceDetails, newConfig: $newConfig, uefi: $uefi, online: $online, stick: $stick, coreInstall: $coreInstall,
           ramMib: $ramMib,
           hardware: { laptop: $laptop, cpu: $cpu, gpus: $gpus, gpuBusIds: $gpuBusIds, maker: $maker },
           suggestedHost: $suggested, hosts: $hosts, standard: $standard, modules: $modules, lockedModules: $locked, disks: $disks,
           needsAgeKey: $needsAgeKey, ageKeyFrom: $ageKeyFrom, tokens: $tokens, timeZones: $timeZones, locales: $locales }' >&3
    rm -f "$WORK/age-key.txt"
}

main() {
    parse_args "$@"
    setup
    if ((DESCRIBE)); then
        describe
        exit 0
    fi
    printf '%sFresh SuccubiOS install.%s Questions first; nothing is written to any disk until you type YES.\n' "$BOLD" "$RESET"
    if ((DRY_RUN)); then info "Dry run: it stops before touching any disk."; fi

    find_os
    check_uefi
    check_memory
    check_network
    if ((RESUME)); then
        resume
        exit 0
    fi
    find_repo
    copy_source
    choose_host
    choose_user
    check_machine
    given_keyboard
    choose_remote_access
    use_host_keymap
    find_age_key
    find_personal_secrets
    unmount_scans # the sticks aren't needed anymore
    choose_disk
    check_hardware_config

    load_modules
    init_selection
    if ((UNATTENDED)); then given_modules; else pick_modules; fi
    apply_modules
    choose_builder
    find_deferred
    if ((!DRY_RUN)); then
        step "Passwords"
        USER_HASH=$(Q=password new_password "Password for $USERNAME")
        if ((UNATTENDED)) && [[ -n ${GIVEN[rootPassword]+x} ]]; then
            ROOT_HASH=$(Q=rootPassword new_password "Password for root")
        elif ((UNATTENDED)) || confirm "Same password for root (only used for console fallback logins)?" y; then
            ROOT_HASH=$USER_HASH
        else
            ROOT_HASH=$(new_password "Password for root")
        fi
        # Before anything is wiped, not when disko asks for it.
        if ((UNATTENDED)) && [[ -z ${GIVEN[luksPassphrase]-} ]]; then
            die "The answers file has no \"luksPassphrase\" for the disk, and nobody is here to ask."
        fi
    fi
    until evaluate; do
        ((!UNATTENDED)) || die "Aborted: the configuration doesn't evaluate ($WORK/eval.log has all of it). Nothing was written to any disk."
        confirm "Change the modules and evaluate again?" y || die "Aborted: the configuration doesn't evaluate. The patched copy is in $CONFIG_DIR."
        pick_modules
        apply_modules
        find_deferred
    done
    hardware_notes
    show_summary

    if ((DRY_RUN)); then
        step "Dry run done"
        info "Stopped before touching any disk. The patched config is in $CONFIG_DIR."
        exit 0
    fi
    confirm_wipe
    free_install_root
    run_disko
    remember_boot_partition
    if [[ -n $AGE_KEY ]]; then
        install -D -m 0400 -o root -g root "$AGE_KEY" "$TARGET/var/lib/sops-nix/key.txt"
        ok "Age key installed to /var/lib/sops-nix/key.txt."
    fi
    pin_host_key
    save_state
    install_nixos
    set_passwords
    place_config
    carry_personal_secrets
    carry_network_connections
    set_next_boot
    finish
}

# Only when run, not when sourced (e.g. to test single functions).
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main "$@"; fi
