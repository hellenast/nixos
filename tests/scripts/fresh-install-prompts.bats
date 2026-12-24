#!/usr/bin/env bats
# fresh-install.sh's questions and its progress line.

load helpers
load system

setup() {
    common_setup
    fake_machine
}

# --- ask, confirm, choose ----------------------------------------------

@test "ask: the answer, or the default for an empty one" {
    ANSWERS=$'typed\n\n\n' sys 'ask "Name" fallback; ask "Name" fallback; echo "[$(ask "Other")]"'
    [ "$status" -eq 0 ]
    [ "$output" = $'typed\nfallback\n[]' ]
}

@test "ask: no input left stops the install" {
    sys 'ask "Name" </dev/null; echo not reached'
    [ "$status" -eq 1 ]
    [[ $output == *"No input, aborting."* ]]
    [[ $output != *"not reached"* ]]
}

@test "confirm: yes and no in any case, the default for Enter, and again for anything else" {
    ANSWERS=$'y\nNO\n\n\nmaybe\nYes\n' sys '
        confirm "One?" && echo one=yes
        confirm "Two?" || echo two=no
        confirm "Three?" && echo three=yes
        confirm "Four?" n || echo four=no
        confirm "Five?" && echo five=yes'
    [ "$status" -eq 0 ]
    [ "$output" = $'one=yes\ntwo=no\nthree=yes\nfour=no\nfive=yes' ]
}

@test "confirm: no input left stops the install" {
    sys 'confirm "Sure?" </dev/null; echo not reached'
    [ "$status" -eq 1 ]
    [[ $output == *"No input, aborting."* ]]
}

@test "choose: a number in range, with leading zeros, or the default" {
    ANSWERS=$'2\n03\n\n' sys 'choose 3; choose 3; choose 3 1'
    [ "$status" -eq 0 ]
    [ "$output" = $'2\n3\n1' ]
}

@test "choose: asks again for anything that isn't one of the numbers" {
    ANSWERS=$'0\n4\nx\n\n2\n' sys 'choose 3'
    [ "$status" -eq 0 ]
    [ "$(grep -c 'Enter a number from 1 to 3' <<<"$output")" -eq 4 ]
    [ "${lines[-1]}" = 2 ]
}

@test "choose: with no answers left it stops, instead of asking forever" {
    ANSWERS='x' sys 'choice=$(choose 3); echo "not reached: $choice"'
    [ "$status" -eq 1 ]
    [[ $output == *"No input, aborting."* ]]
    [[ $output != *"not reached"* ]]
    [ "$(grep -c 'Enter a number from 1 to 3' <<<"$output")" -eq 1 ]
}

# --- new_password -------------------------------------------------------

@test "new_password: asked twice, hashed" {
    ANSWERS=$'secret\nsecret\n' sys 'new_password "Password for tester" 2>/dev/null'
    [ "$status" -eq 0 ]
    [ "$output" = hash-of-secret ]
}

@test "new_password: an empty one and two that differ are asked again" {
    ANSWERS=$'\none\ntwo\nthree\nthree\n' sys 'new_password "Password"'
    [ "$status" -eq 0 ]
    [[ $output == *"It can't be empty."* ]]
    [[ $output == *"They don't match."* ]]
    [ "${lines[-1]}" = hash-of-three ]
}

@test "new_password: no input left stops the install, at either question" {
    sys 'new_password "Password" </dev/null'
    [ "$status" -eq 1 ]
    ANSWERS='only-once' sys 'new_password "Password"'
    [ "$status" -eq 1 ]
    [[ $output == *"No input, aborting."* ]]
}

# --- The progress line ----------------------------------------------------

@test "rx_bytes: every interface's bytes but loopback's" {
    sys rx_bytes
    [ "$output" = 2097152 ]
}

@test "rx_bytes, free_mib: 0 where the kernel doesn't say" {
    rm "$ROOTFS/proc/net/dev" "$ROOTFS/proc/meminfo"
    sys 'rx_bytes; free_mib'
    [ "$output" = $'0\n0' ]
}

@test "free_mib: MemAvailable, in MiB" {
    sys free_mib
    [ "$output" = 12000 ]
}

@test "with_progress: the command's output goes to the log, its status comes back" {
    sys 'with_progress "working" "$T/cmd.log" bash -c "echo out; echo err >&2; exit 3" || echo "status=$?"
         echo "elapsed=$ELAPSED"; cat "$T/cmd.log"'
    [[ $output =~ ^status=3$'\n'elapsed=[01]$'\n'out$'\n'err$ ]]
}

@test "with_progress: on a terminal, a status line while it runs, cleared after" {
    # The command ends once the status line has been drawn a few times
    # (each turn of the loop sleeps, and the stand-in counts them).
    echo 'if ((call >= 3)); then touch "$T/drawn"; fi' >"$T/hook/sleep"
    FAKE_TTY=1 sys 'with_progress "working" "$T/cmd.log" bash -c "until [[ -e \$T/drawn ]]; do :; done"; echo " status=$?"'
    [ "$status" -eq 0 ]
    [[ $output == *"working "[01]"s · 0 MiB downloaded · "[01]"s of CPU · 12000 MiB RAM free"* ]]
    [[ $output == *$'\r\e[K status=0' ]]
}

@test "with_progress: says when memory is nearly gone" {
    printf 'MemAvailable:   204800 kB\n' >"$ROOTFS/proc/meminfo"
    echo 'if ((call >= 2)); then touch "$T/drawn"; fi' >"$T/hook/sleep"
    FAKE_TTY=1 sys 'with_progress "working" "$T/cmd.log" bash -c "until [[ -e \$T/drawn ]]; do :; done"'
    [[ $output == *"200 MiB RAM free — nearly out of memory!"* ]]
}

# --- fetch_inputs ---------------------------------------------------------

@test "fetch_inputs: each direct input, counted" {
    config
    sys fetch_inputs
    [ "$status" -eq 0 ]
    [[ $output == *"Downloading the 2 flake inputs"* ]]
    [[ $output =~ "[1/2] nixpkgs ("[01]"s)" ]]
    [[ $output =~ "[2/2] home-manager ("[01]"s)" ]]
    [ "$(calls '^nix eval.*fetchTree' | wc -l)" -eq 2 ]
}

@test "fetch_inputs: one that can't be downloaded is left to the evaluation" {
    config
    fails nix-fetch 1
    sys fetch_inputs
    [ "$status" -eq 0 ]
    [[ $output == *"[1/2] nixpkgs: couldn't download it now; the evaluation tries again."* ]]
    [[ $output =~ "[2/2] home-manager ("[01]"s)" ]]
}

@test "fetch_inputs: nothing to do without a flake.lock, or when it can't be read" {
    config
    fails nix-inputs 1
    sys 'fetch_inputs; echo "rc=$?"'
    [ "$output" = "rc=0" ]
    rm "$WORK/config/flake.lock"
    sys 'fetch_inputs; echo "rc=$?"'
    [ "$output" = "rc=0" ]
    [ "$(calls '^nix' | wc -l)" -eq 1 ]
}
