#!/usr/bin/env bash
# Builds the system for a machine that fresh-install.sh is installing, here,
# and sends it over: for a machine with too little RAM to build its own
# (docs/installing.md). The install there (`sudo fresh-install`, answering
# yes to having another machine build it, or --build-elsewhere) sets up the
# disk and then waits for this.
#
# Usage: nix run github:hellenast/succubi-os#build-for -- ADDRESS
#   ADDRESS  the machine being installed, as its waiting installer shows it
# (the flake's `build-for` package is this script; any machine with Nix
# runs it, whatever it has installed)
#
# What it does:
#   1. Logs in to the live ISO there as nixos (asking that user's password,
#      once: `passwd` there sets one) and leaves this machine's SSH key for
#      nixos and root, so nothing is asked again.
#   2. Fetches the config the installer patched for that machine (its
#      hardware, disk and modules) and builds its system from it, here,
#      with the commit of the OS its flake.lock pins: the one on the
#      stick, which GitHub has. (Not from a stick built out of changes
#      nobody committed: its lock points at a copy only that stick has.)
#   3. Copies the system into the new disk's store (/mnt there). What the
#      public cache has, that machine downloads by itself; the rest comes
#      from this one.
#   4. Tells the waiting installer, which carries on.
set -euo pipefail

die() {
    echo "!! $*" >&2
    exit 1
}
step() { printf '\n==> %s\n' "$*"; }

address=${1-}
[[ -n $address && $address != -* ]] || die "Usage: build-for ADDRESS (the machine being installed)"
address=${address#*@}
work=/root/fresh-install # fresh-install.sh's, on the live ISO
tmp=$(mktemp -d)
trap 'ssh "${ssh_opts[@]}" -O exit "root@$address" 2>/dev/null || true; rm -rf "$tmp"' EXIT

# The live ISO makes a new host key at every boot: checking it against
# known_hosts would only ever complain. One connection is kept open and
# shared, so the password is asked once.
ssh_opts=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR
    -o ControlMaster=auto -o "ControlPath=$tmp/ssh-%C" -o ControlPersist=600)
# shellcheck disable=SC2029 # what's run there is put together here, on purpose
remote() { ssh "${ssh_opts[@]}" "root@$address" "$@"; }

step "Logging in to $address"
if ! ssh "${ssh_opts[@]}" -o BatchMode=yes "root@$address" true 2>/dev/null; then
    key=''
    for file in ~/.ssh/id_ed25519.pub ~/.ssh/id_ecdsa.pub ~/.ssh/id_rsa.pub; do
        if [[ -f $file ]]; then
            key=$(<"$file")
            break
        fi
    done
    [[ -n $key ]] || die "No SSH key here (~/.ssh/id_ed25519.pub): ssh-keygen -t ed25519 makes one."
    echo "    As nixos (its password is the one set there with passwd):"
    # shellcheck disable=SC2029 # the key is meant to expand here
    ssh "${ssh_opts[@]}" -o ControlMaster=no "nixos@$address" \
        "mkdir -p ~/.ssh && echo '$key' >>~/.ssh/authorized_keys && sudo install -D -m 600 ~/.ssh/authorized_keys /root/.ssh/authorized_keys" ||
        die "Couldn't log in to nixos@$address."
    remote true || die "The key is there, but root@$address still refuses."
fi
echo "    In."

step "Waiting for the install there to have the disk ready"
until remote "test -s $work/state && mountpoint -q /mnt"; do sleep 3; done
host=$(remote "sed -n 's/^HOST=//p' $work/state")
[[ $host =~ ^[A-Za-z0-9._-]+$ ]] || die "Couldn't read which machine is being installed from $work/state."
echo "    It's installing $host."

step "Fetching its config"
mkdir "$tmp/config"
remote "tar -C $work/config -cf - ." | tar -C "$tmp/config" -xf -
[[ -f $tmp/config/flake.nix ]] || die "No flake.nix in what came from $work/config."
# (Two spellings: the ISO's ready-made lock is indented, one worked out on the spot isn't.)
if grep -qE '"type": ?"path"' "$tmp/config/flake.lock" 2>/dev/null; then
    die "That stick was built from a SuccubiOS with changes that aren't committed, which only the stick has: this machine can't build it. Install from a stick built from a commit."
fi

step "Building $host's system here"
system=$(nix --extra-experimental-features "nix-command flakes" build --no-link --print-out-paths \
    "path:$tmp/config#nixosConfigurations.$host.config.system.build.toplevel")
[[ $system == /nix/store/* ]] || die "The build gave no system."
echo "    $system"

step "Copying it to $address's new disk (it downloads what the public cache has by itself)"
NIX_SSHOPTS="${ssh_opts[*]}" nix --extra-experimental-features "nix-command flakes" copy \
    --no-check-sigs --substitute-on-destination \
    --to "ssh://root@$address?remote-store=local%3Froot=%2Fmnt" "$system"

step "Telling the installer"
remote "test -f /mnt$system/nixos-version" || die "The system isn't whole in /mnt$system over there."
remote "echo '$system' >$work/system"
echo "    Done: the install over there carries on by itself."
