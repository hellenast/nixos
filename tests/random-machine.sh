#!/usr/bin/env bash
# A machine nobody has: made up the way fresh-install.sh makes a new one,
# in a config repo of its own, with its hardware and its modules picked at
# random, then evaluated whole, as the installer does before it wipes a
# disk.
#
# The machines in hosts/ only ever try a few selections of modules, and
# the installer lets anyone pick any other. Each run here tries a few
# more: every module is on in about half of them and off in the other
# half, next to a different set of others each time, so over the runs
# every module gets evaluated with and without each of the others. What
# it catches is a module that only works with another one on (and has no
# rule saying so in the installer's MODULE_NEEDS), or only on a laptop,
# or only with the age key there.
#
# It goes through the installer's own functions (new_host, set_host_line,
# the picker's switch_module, apply_modules, evaluate), sourced from
# fresh-install.sh, with a copy of this repo as the OS and a config repo
# made from its template: nothing here is changed, and nothing is built.
#
#   tests/random-machine.sh             four machines, from a new seed
#   tests/random-machine.sh SEED        the machine a run named SEED made
#   tests/random-machine.sh -n 20       twenty machines
#   tests/random-machine.sh -o DIR      keep each one's variables.nix and
#                                       evaluation log in DIR/<seed>/
#
# A failure prints its seed. The same seed makes the same machine
# anywhere, as long as the repo's modules and machines are the same: the
# choices come from SHA-256 of the seed, not from the shell's $RANDOM.
#
# GitHub runs it on every push and flake bump (.github/workflows/check.yml).

set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
new_machine=random-machine
count='' out='' first_seed=''

while (($#)); do
    case $1 in
        -n | --count)
            count=${2-}
            [[ $count =~ ^[1-9][0-9]*$ ]] || { echo "$1 needs a number of machines." >&2; exit 2; }
            shift
            ;;
        -o | --output)
            out=${2-}
            [[ -n $out ]] || { echo "$1 needs a folder." >&2; exit 2; }
            shift
            ;;
        -h | --help)
            sed -n '2,/^$/{ s/^# \{0,1\}//; p }' "${BASH_SOURCE[0]}"
            exit 0
            ;;
        -*) echo "Unknown option $1 (see --help)." >&2; exit 2 ;;
        *)
            [[ -z $first_seed ]] || { echo "Only one seed, please (see --help)." >&2; exit 2; }
            first_seed=$1
            ;;
    esac
    shift
done
# A seed given names one machine; without one, a few new ones.
if [[ -z $count ]]; then count=$([[ -n $first_seed ]] && echo 1 || echo 4); fi
if [[ -z $first_seed ]]; then first_seed=$(od -An -N4 -tu4 /dev/urandom | tr -d ' '); fi
[[ $first_seed =~ ^[0-9]+$ ]] || { echo "The seed is a number (see --help)." >&2; exit 2; }
if [[ -n $out ]]; then mkdir -p "$out" && out=$(cd "$out" && pwd); fi

# The installer's functions. Sourcing it also sets what it sets for nix
# (flakes on, downloads that give up instead of hanging).
# shellcheck source-path=SCRIPTDIR source=../fresh-install.sh
source "$repo/fresh-install.sh"

root=$(mktemp -d "${TMPDIR:-/tmp}/random-machine.XXXXXX")
trap 'rm -rf "$root"' EXIT

# rand N — REPLY becomes a number from 0 to N-1: the next one the seed
# gives. pick A B... — REPLY becomes one of them.
SEED='' DRAW=0
rand() {
    local hash
    hash=$(printf '%s:%s' "$SEED" "$DRAW" | sha256sum)
    DRAW=$((DRAW + 1))
    REPLY=$((16#${hash:0:8} % $1))
}
pick() {
    rand $#
    REPLY=${*:REPLY+1:1}
}

# The repo as it is now, uncommitted changes and new files included,
# without .git or what git ignores (a `result` link, say): what
# `nix eval` would see of it. Copied once; each machine starts from it.
copy_repo() {
    local file
    mkdir -p "$root/repo"
    if git -C "$repo" rev-parse --git-dir >/dev/null 2>&1; then
        while IFS= read -r -d '' file; do
            if [[ -e $repo/$file || -L $repo/$file ]]; then (cd "$repo" && cp --parents -P -- "$file" "$root/repo/"); fi
        done < <(git -C "$repo" ls-files -z --cached --others --exclude-standard)
    else
        cp -r --no-preserve=mode "$repo/." "$root/repo/"
        rm -rf "$root/repo/.git" "$root/repo/result"
    fi
}

# set_var NAME VALUE — the machine's `NAME = VALUE;`, added above
# disabledModules when the template leaves NAME to the shared variables.nix.
set_var() {
    local file
    file=$(host_file)
    if grep -qE "^[[:space:]]*$1 = .*;[[:space:]]*$" "$file"; then
        set_host_line "$1" "$2"
    else
        NAME=$1 VALUE=$2 awk '/^[[:space:]]*disabledModules = \[/ { print "  " ENVIRON["NAME"] " = " ENVIRON["VALUE"] ";" } { print }' \
            "$file" >"$file.new"
        mv "$file.new" "$file"
    fi
}

# One machine, from SEED. Returns what its evaluation returned.
machine() {
    local template laptop vendor cpu gpus ids low key module status=0
    local -a templates
    DRAW=0
    WORK=$root/$SEED
    CONFIG_DIR=$WORK/config
    HOST=$new_machine
    # A new config repo, as the installer starts one (copy_source), built
    # with the copy of the OS.
    mkdir -p "$CONFIG_DIR/hosts"
    cp -r "$OS_DIR/templates/config/." "$CONFIG_DIR/"
    cp "$root/flake.lock" "$CONFIG_DIR/flake.lock"

    step "Machine $SEED"

    # A new machine, from one of the example machines' settings (its
    # keyboard, monitors and so on), as "a new machine" in the installer
    # does it from a machine the config already has.
    mapfile -t templates < <(list_hosts "$OS_DIR")
    pick "${templates[@]}"
    template=$REPLY
    cp -r "$OS_DIR/hosts/$template" "$CONFIG_DIR/hosts/$template"
    new_host "$HOST" "$template" >/dev/null
    cp "$CONFIG_DIR/hosts/$template/hardware-configuration.nix" "$CONFIG_DIR/hosts/$HOST/"
    rm -rf "${CONFIG_DIR:?}/hosts/$template"

    # Its hardware: what check_machine would set from what it detects.
    pick true false
    laptop=$REPLY
    vendor='""'
    if [[ $laptop == true ]]; then
        pick '""' '"asus"'
        vendor=$REPLY
    fi
    pick amd intel
    cpu=$REPLY
    pick amd intel nvidia 'amd nvidia' 'intel nvidia'
    gpus=$REPLY
    ids='{ }'
    case $gpus in
        'amd nvidia') ids='{ amd = "PCI:6:0:0"; nvidia = "PCI:1:0:0"; }' ;;
        'intel nvidia') ids='{ intel = "PCI:0:2:0"; nvidia = "PCI:1:0:0"; }' ;;
    esac
    rand 4
    low=$([[ $REPLY == 0 ]] && echo true || echo false)
    set_var isLaptop "$laptop"
    set_var vendor "$vendor"
    set_var cpu "\"$cpu\""
    set_var gpus "[ \"${gpus// /\" \"}\" ]"
    set_var gpuBusIds "$ids"
    set_var lowMemory "$low"

    # One install in four finds no age key, and leaves the secrets out.
    rand 4
    key=$([[ $REPLY == 0 ]] && echo no || echo yes)
    # With one, the config has secrets: the made-up ones the boot test
    # uses (tests/secrets), which is all an evaluation asks for.
    AGE_KEY=''
    if [[ $key == yes ]]; then
        AGE_KEY=$WORK/age-key
        mkdir -p "$CONFIG_DIR/secrets"
        cp "$OS_DIR/tests/secrets/secrets.yaml" "$CONFIG_DIR/secrets/secrets.yaml"
    fi

    # The modules: the picker's own rules, with a coin for each one it
    # offers. A module switched on brings what it needs; one switched off
    # takes along what needs it.
    MOD_KEYS=() MOD_FILE=() MOD_GROUP=() MOD_REPO=() MOD_ON=() MOD_DESC=() MOD_LOCKED=()
    load_modules
    init_selection
    for module in "${MOD_KEYS[@]}"; do
        if is_required "$module"; then continue; fi
        rand 2
        switch_module "$module" "$REPLY" quiet
    done
    apply_modules

    info "From $template: $([[ $laptop == true ]] && echo laptop || echo desktop), vendor $vendor, $cpu CPU, GPUs: $gpus, lowMemory $low, age key: $key"
    info "Modules $(module_changes | sed 's/; back in:.*//')"

    evaluate || status=$?

    if [[ -n $out ]]; then
        mkdir -p "$out/$SEED"
        cp "$(host_file)" "$out/$SEED/variables.nix"
        cp "$WORK/eval.log" "$out/$SEED/eval.log" 2>/dev/null || true
    fi
    if ((status)); then
        printf '\n' >&2
        warn "Machine $SEED doesn't evaluate. Its hosts/$new_machine/variables.nix:"
        sed 's/^/    /' "$(host_file)" >&2
        warn "The same machine again: tests/random-machine.sh $SEED"
    fi
    rm -rf "$WORK"
    return "$status"
}

copy_repo
# The copy is the OS the machines are built with: where the installer
# finds its modules and the template, and what the config's flake.lock
# names (build_lock does the same for an install).
OS_DIR=$root/repo
find_os
nix eval --raw "$OS_FLAKE#lib.configLock" >"$root/flake.lock"
failed=()
for ((i = 0; i < count; i++)); do
    SEED=$((first_seed + i))
    machine || failed+=("$SEED")
done

step "Done"
if ((${#failed[@]})); then
    warn "${#failed[@]} of $count machines don't evaluate: ${failed[*]}"
    exit 1
fi
ok "$count of $count machines evaluate (seeds $first_seed to $((first_seed + count - 1)))."
