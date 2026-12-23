#!/usr/bin/env bats
# fresh-install.sh and the machine it's on: the hardware it detects, the
# machine it picks or makes in hosts/, what it brings in line with the
# hardware, the keyboard, the age key, the tokens on the stick and the
# hardware-configuration.nix.

load helpers
load system

setup() {
    common_setup
    fake_machine
    config
}

# The machine's settings as the installer sees them: `sys` with the
# detection already done by hand.
detected() { # LAPTOP CPU GPUS CODE
    sys "DETECTED_LAPTOP=$1 DETECTED_CPU=$2 DETECTED_GPUS='$3'; $4"
}

# --- host_eval, pin_host_key ---------------------------------------------

@test "host_eval: the machine's variables over the shared ones" {
    sys 'HOST=lap; host_eval v.cpu; echo; host_eval "toString (builtins.length v.sshAuthorizedKeys)"'
    [ "$output" = $'intel\n1' ]
    [ "$(calls '^nix eval' | head -n 1)" = "nix eval --impure --raw --expr let user = $WORK/config/hosts/lap/user.json; v = import $WORK/config/variables.nix // (if builtins.pathExists user then builtins.fromJSON (builtins.readFile user) else { }) // import $WORK/config/hosts/lap/variables.nix; in v.cpu" ]
}

@test "host_eval: the machine's own user.json over the shared one, and its variables.nix over both" {
    echo '{ "sshAuthorizedKeys": [ "ssh-ed25519 AAAAone a@b", "ssh-ed25519 AAAAtwo c@d" ] }' >"$WORK/config/hosts/lap/user.json"
    sys 'HOST=lap; host_eval "toString (builtins.length v.sshAuthorizedKeys)"; HOST=desk; host_eval "toString (builtins.length v.sshAuthorizedKeys)"'
    [ "$output" = $'2\n1' ]
    sed -i 's/^  disk = .*/&\n  sshAuthorizedKeys = [ ];/' "$WORK/config/hosts/lap/variables.nix"
    sys 'HOST=lap; host_eval "toString (builtins.length v.sshAuthorizedKeys)"'
    [ "$output" = 0 ]
}

@test "pin_host_key: a new host key, pinned in the machine's variables" {
    sys 'HOST=lap; pin_host_key'
    [ "$status" -eq 0 ]
    [[ $output == *"hosts/lap: sshHostKey pinned."* ]]
    [ -f "$TARGET/etc/ssh/ssh_host_ed25519_key" ]
    grep -qF 'sshHostKey = "ssh-ed25519 AAAAFAKEKEY";' <(variables lap)
    [ "$(calls '^ssh-keygen')" = "ssh-keygen -q -t ed25519 -N  -C root@lap -f $TARGET/etc/ssh/ssh_host_ed25519_key" ]
}

@test "pin_host_key: not on a machine without an SSH server, and said when there's no line to pin it in" {
    no_shared_keys
    sys 'HOST=lap; pin_host_key; echo "rc=$?"'
    [ "$output" = "rc=0" ]
    [ -z "$(calls '^ssh-keygen')" ]
    config
    sed -i '/sshHostKey/d' "$WORK/config/hosts/lap/variables.nix"
    sys 'HOST=lap; pin_host_key'
    [ "$status" -eq 0 ]
    [[ $output == *"has no 'sshHostKey = ...;' line, so its SSH host key isn't pinned"* ]]
    [ -z "$(calls '^ssh-keygen')" ]
}

# --- detect_hardware --------------------------------------------------------

show_detected='detect_hardware; echo "laptop=$DETECTED_LAPTOP cpu=$DETECTED_CPU gpus=[$DETECTED_GPUS] maker=[$DETECTED_MAKER] vendor=[$DETECTED_VENDOR]"
    for v in amd intel nvidia; do echo "$v=${DETECTED_BUS_IDS[$v]-}"; done'

@test "detect_hardware: a desktop with one AMD card" {
    gpu 0000:0a:00.0 0x1002 boot
    # Not display controllers, or not from a maker it knows.
    mkdir -p "$ROOTFS/sys/bus/pci/devices/0000:00:1f.3" "$ROOTFS/sys/bus/pci/devices/0000:05:00.0"
    echo 0x040300 >"$ROOTFS/sys/bus/pci/devices/0000:00:1f.3/class"
    gpu 0000:05:00.0 0x1234
    sys "$show_detected"
    [ "$output" = $'laptop=0 cpu=amd gpus=[amd] maker=[Some Maker] vendor=[]\namd=PCI:10:0:0\nintel=\nnvidia=' ]
}

@test "detect_hardware: an ASUS laptop with Intel and NVIDIA graphics" {
    mkdir -p "$ROOTFS/sys/class/power_supply/BAT0" "$ROOTFS/sys/class/power_supply/AC" "$ROOTFS/sys/class/power_supply/hidpp_battery_0"
    echo Battery >"$ROOTFS/sys/class/power_supply/BAT0/type"
    echo Mains >"$ROOTFS/sys/class/power_supply/AC/type"
    printf 'vendor_id\t: GenuineIntel\n' >"$ROOTFS/proc/cpuinfo"
    echo 'ASUSTeK COMPUTER INC.' >"$ROOTFS/sys/class/dmi/id/sys_vendor"
    gpu 0000:00:02.0 0x8086 boot
    gpu 0000:01:00.0 0x10de
    sys "$show_detected"
    [ "$output" = $'laptop=1 cpu=intel gpus=[intel nvidia] maker=[ASUSTeK COMPUTER INC.] vendor=[asus]\namd=\nintel=PCI:0:2:0\nnvidia=PCI:1:0:0' ]
}

@test "detect_hardware: a mouse's battery isn't a laptop's; the chassis type is" {
    mkdir -p "$ROOTFS/sys/class/power_supply/hidpp_battery_0"
    echo Battery >"$ROOTFS/sys/class/power_supply/hidpp_battery_0/type"
    echo Device >"$ROOTFS/sys/class/power_supply/hidpp_battery_0/scope"
    sys 'detect_hardware; echo "laptop=$DETECTED_LAPTOP"'
    [ "$output" = "laptop=0" ]
    echo 10 >"$ROOTFS/sys/class/dmi/id/chassis_type"
    rm "$ROOTFS/proc/cpuinfo" "$ROOTFS/sys/class/dmi/id/sys_vendor"
    sys 'detect_hardware; echo "laptop=$DETECTED_LAPTOP cpu=[$DETECTED_CPU] maker=[$DETECTED_MAKER]"'
    [ "$output" = "laptop=1 cpu=[] maker=[]" ]
}

@test "detect_hardware: two cards from one maker: the one the firmware booted on; a PCI domain other than 0" {
    gpu 0000:01:00.0 0x10de
    gpu 0000:02:00.0 0x10de boot
    gpu 0000:03:00.0 0x10de
    gpu 0001:0b:1f.7 0x1002
    sys "$show_detected"
    [ "${lines[1]}" = 'amd=PCI:11@1:31:7' ]
    [ "${lines[3]}" = 'nvidia=PCI:2:0:0' ]
}

# --- The machines in hosts/ ---------------------------------------------------

@test "describe_host: laptop or desktop, CPU, GPUs, keyboard" {
    sys 'HOST=other; describe_host desk; describe_host lap; echo "HOST=$HOST"'
    [ "$output" = $'desktop, amd CPU, GPUs: amd, keyboard: us intl\nlaptop, intel CPU, GPUs: intel, keyboard: br (abnt2)\nHOST=other' ]
}

@test "describe_host, host_score: a machine whose variables don't evaluate" {
    echo BROKEN >>"$WORK/config/hosts/lap/variables.nix"
    detected 1 intel intel 'describe_host lap; host_score lap'
    [ "$output" = $'(its variables.nix does not evaluate)\n0' ]
}

@test "host_score: a point for laptop or not, one for the CPU, two for the GPUs" {
    detected 1 intel intel 'host_score lap; host_score desk'
    [ "$output" = $'4\n0' ]
    detected 0 intel 'amd' 'host_score desk; host_score lap'
    [ "$output" = $'3\n1' ]
}

@test "choose_host: --host picks the machine" {
    sys 'HOST_ARG=lap; choose_host; echo "HOST=$HOST"'
    [ "$status" -eq 0 ]
    [[ $output == *"This one: desktop, amd CPU, GPUs: none found"* ]]
    [[ $output == *"lap: laptop, intel CPU, GPUs: intel, keyboard: br (abnt2)"* ]]
    [ "${lines[-1]}" = 'HOST=lap' ]
}

@test "choose_host: a --host that isn't in hosts/, a copy with no machines, and one that doesn't evaluate" {
    sys 'HOST_ARG=nope; choose_host'
    [ "$status" -eq 1 ]
    [[ $output == *"--host nope: there's no hosts/nope/variables.nix."* ]]
    echo BROKEN >>"$WORK/config/hosts/lap/variables.nix"
    sys 'HOST_ARG=lap; choose_host'
    [ "$status" -eq 1 ]
    [[ $output == *"hosts/lap/variables.nix doesn't evaluate"* ]]
    rm -r "$WORK/config/hosts"
    sys 'choose_host'
    [ "$status" -eq 1 ]
    [[ $output == *"This copy has no machines in hosts/."* ]]
}

@test "choose_host: the menu suggests the machine whose hardware matches" {
    mkdir -p "$ROOTFS/sys/class/power_supply/BAT0"
    echo Battery >"$ROOTFS/sys/class/power_supply/BAT0/type"
    printf 'vendor_id\t: GenuineIntel\n' >"$ROOTFS/proc/cpuinfo"
    gpu 0000:00:02.0 0x8086 boot
    ANSWERS='' sys 'choose_host; echo "HOST=$HOST"'
    [ "$status" -eq 0 ]
    [[ $output == *"This one: laptop, intel CPU, GPUs: intel"* ]]
    [[ $output == *" 2) lap                laptop, intel CPU, GPUs: intel, keyboard: br (abnt2)  ← matches"* ]]
    [[ $output == *" 3) a new machine, starting from a copy of one of these"* ]]
    [ "${lines[-1]}" = 'HOST=lap' ]
}

@test "pick_host: a machine by its number" {
    ANSWERS='1' detected 1 intel intel 'pick_host; echo "HOST=$HOST"'
    [ "${lines[-1]}" = 'HOST=desk' ]
}

@test "pick_host: a new machine, named, from another's settings" {
    # The name: not a hostname, taken, then fine. From the first machine.
    ANSWERS=$'3\nBad_Name\nlap\nnew-box\n1\n' detected 1 intel intel 'pick_host; echo "HOST=$HOST"'
    [ "$status" -eq 0 ]
    [[ $output == *"Not a valid hostname."* ]]
    [[ $output == *"hosts/lap already exists."* ]]
    [[ $output == *"hosts/new-box: new, starting from desk's settings."* ]]
    [ "${lines[-1]}" = 'HOST=new-box' ]
    [ "$(head -n 2 "$WORK/config/hosts/new-box/variables.nix")" = $'# new-box: set up by fresh-install.sh, from desk\'s settings.\n{' ]
}

# --- choose_remote_access ---------------------------------------------------

@test "choose_remote_access: a machine already in hosts/ keeps it by default" {
    before=$(variables lap)
    ANSWERS='' sys 'HOST=lap USERNAME=tester; choose_remote_access; echo "SSH_STATUS=$SSH_STATUS"'
    [ "$status" -eq 0 ]
    [[ $output == *"lets these SSH keys log in to the machine, as tester and as root"* ]]
    [[ $output == *"with no password: tester@desk."* ]]
    [ "${lines[-1]}" = 'SSH_STATUS=on, for: tester@desk' ]
    [ "$(variables lap)" = "$before" ]
}

@test "choose_remote_access: a new machine goes without by default: an empty list, no host key" {
    sed -i 's/sshHostKey = null;/sshHostKey = "ssh-ed25519 AAAAlap";/' "$WORK/config/hosts/lap/variables.nix"
    ANSWERS='' sys 'HOST=lap USERNAME=tester NEW_HOST=1; choose_remote_access; echo "SSH_STATUS=$SSH_STATUS"
        host_eval "toString (builtins.length v.sshAuthorizedKeys)"'
    [ "$status" -eq 0 ]
    [[ $output == *"hosts/lap: sshAuthorizedKeys = [ ]: no remote access, no SSH server."* ]]
    [ "${lines[-2]}" = 'SSH_STATUS=off: no SSH server' ]
    [ "${lines[-1]}" = 0 ]
    v=$(variables lap)
    grep -qF 'sshHostKey = null;' <<<"$v"
    # Added before the closing brace, which stays the last line.
    [ "$(tail -n 2 <<<"$v")" = $'  sshAuthorizedKeys = [ ];\n}' ]
}

@test "choose_remote_access: --no-ssh answers without asking; a list of the machine's own is emptied in place" {
    sed -i 's/^  disk = .*/&\n  sshAuthorizedKeys = [ "ssh-ed25519 AAAAother someone@else" ];/' "$WORK/config/hosts/desk/variables.nix"
    ANSWERS='' sys 'HOST=desk USERNAME=tester NO_SSH=1; choose_remote_access'
    [ "$status" -eq 0 ]
    [[ $output == *"someone@else"* ]]
    [[ $output != *"Allow remote access"* ]]
    v=$(variables desk)
    grep -qF 'sshAuthorizedKeys = [ ];' <<<"$v"
    [ "$(grep -c sshAuthorizedKeys <<<"$v")" = 1 ]
}

@test "choose_remote_access: a yes to a new machine keeps it; a key without a comment shown by its start" {
    sed -i 's/ tester@desk//' "$WORK/config/user.json"
    ANSWERS='y' sys 'HOST=lap USERNAME=tester NEW_HOST=1; choose_remote_access; echo "SSH_STATUS=$SSH_STATUS"'
    [ "$status" -eq 0 ]
    [ "${lines[-1]}" = 'SSH_STATUS=on, for: ssh-ed25519 AAAAdesktop...' ]
    ! grep -q sshAuthorizedKeys <(variables lap)
}

@test "choose_remote_access: nothing to ask on a machine that lets no key in" {
    no_shared_keys
    ANSWERS='' sys 'HOST=lap USERNAME=tester; choose_remote_access; echo "SSH_STATUS=$SSH_STATUS"'
    [ "$status" -eq 0 ]
    [[ $output != *"Remote access"* ]]
    [ "${lines[-1]}" = 'SSH_STATUS=off (sshAuthorizedKeys is empty)' ]
}

@test "choose_remote_access: a list over several lines is left to be done by hand" {
    sed -i 's/^  disk = .*/&\n  sshAuthorizedKeys = [\n    "ssh-ed25519 AAAAother someone@else"\n  ];/' "$WORK/config/hosts/desk/variables.nix"
    ANSWERS='n' sys 'HOST=desk USERNAME=tester; choose_remote_access'
    [ "$status" -ne 0 ]
    [[ $output == *"sets sshAuthorizedKeys over several lines; make it [ ] there by hand."* ]]
}

# --- check_machine ------------------------------------------------------------

@test "check_machine: a machine that matches its hardware is left as it is" {
    before=$(variables desk)
    ANSWERS='' detected 0 amd amd 'HOST=desk; check_machine'
    [ "$status" -eq 0 ]
    [ "$(variables desk)" = "$before" ]
}

@test "check_machine: a desktop's settings on a laptop: laptop, CPU, maker and GPUs brought in line" {
    ANSWERS=$'\n\n\n\n' sys 'DETECTED_LAPTOP=1 DETECTED_CPU=intel DETECTED_GPUS="intel nvidia"
        DETECTED_MAKER="ASUSTeK COMPUTER INC." DETECTED_VENDOR=asus
        DETECTED_BUS_IDS=([intel]=PCI:0:2:0 [nvidia]=PCI:1:0:0)
        HOST=desk; check_machine'
    [ "$status" -eq 0 ]
    [[ $output == *"hosts/desk: isLaptop = true."* ]]
    [[ $output == *"says cpu = \"amd\", but this machine's CPU is intel."* ]]
    [[ $output == *"says vendor = \"\", but this laptop's maker is ASUSTeK COMPUTER INC."* ]]
    [[ $output == *"says gpus = [ amd ], but this machine has: intel nvidia."* ]]
    [[ $output == *'gpuBusIds = { intel = "PCI:0:2:0"; nvidia = "PCI:1:0:0"; }, for NVIDIA PRIME.'* ]]
    v=$(variables desk)
    grep -qF 'isLaptop = true;' <<<"$v"
    grep -qF 'cpu = "intel";' <<<"$v"
    grep -qF 'vendor = "asus";' <<<"$v"
    grep -qF 'gpus = [ "intel" "nvidia" ];' <<<"$v"
    grep -qF 'gpuBusIds = { intel = "PCI:0:2:0"; nvidia = "PCI:1:0:0"; };' <<<"$v"
}

@test "check_machine: each change can be declined" {
    before=$(variables desk)
    # Not a laptop; no to the CPU and to the GPUs.
    ANSWERS=$'n\nn\nn\n' detected 1 intel 'intel nvidia' 'HOST=desk; check_machine'
    [ "$status" -eq 0 ]
    [ "$(variables desk)" = "$before" ]
}

@test "check_machine: a laptop's maker on a desktop is for laptops only" {
    ANSWERS=$'n\n\n' detected 1 intel intel 'HOST=lap; check_machine'
    [ "$status" -eq 0 ]
    [[ $output == *"hosts/lap: isLaptop = false."* ]]
    [[ $output == *"says vendor = \"asus\", which is for laptops; this is a desktop."* ]]
    grep -qF 'vendor = "";' <(variables lap)
}

@test "check_machine: a laptop from a maker with no module, and one the firmware doesn't name" {
    ANSWERS=$'\nn\n' sys 'DETECTED_LAPTOP=1 DETECTED_CPU=intel DETECTED_GPUS=intel DETECTED_MAKER=""; HOST=lap; check_machine'
    [[ $output == *"says vendor = \"asus\", but this laptop's maker is unknown."* ]]
    grep -qF 'vendor = "asus";' <(variables lap)
}

@test "check_machine: NVIDIA PRIME with a card whose address wasn't found" {
    sed -i 's/gpus = .*/gpus = [ "amd" "nvidia" ];/' "$WORK/config/hosts/desk/variables.nix"
    ANSWERS='' sys 'DETECTED_CPU=amd DETECTED_GPUS="amd nvidia" DETECTED_BUS_IDS=([nvidia]=PCI:1:0:0); HOST=desk; check_machine'
    [ "$status" -eq 0 ]
    [[ $output == *"No PCI address found for: amd. Set gpuBusIds in hosts/desk/variables.nix by hand"* ]]
    grep -qF 'gpuBusIds = { };' <(variables desk)
}

# --- The keyboard ---------------------------------------------------------------

@test "use_host_keymap: a US keyboard needs nothing" {
    sys 'HOST=desk; use_host_keymap; echo "rc=$?"'
    [ "$output" = "rc=0" ]
    [ -z "$(calls '^loadkeys')" ]
}

@test "use_host_keymap: the ISO's console switches to the machine's keymap" {
    TTY_NAME=/dev/tty1 sys 'HOST=lap; use_host_keymap'
    [[ $output == *"Keyboard switched to br-abnt2, lap's layout"* ]]
    [ "$(calls '^loadkeys')" = 'loadkeys br-abnt2' ]
}

@test "use_host_keymap: where it can't switch (not a console, loadkeys fails), it says to" {
    sys 'HOST=lap; use_host_keymap'
    [[ $output == *"lap uses a br keyboard (br-abnt2). Switch this session to that layout"* ]]
    fails loadkeys 1
    TTY_NAME=/dev/tty1 sys 'HOST=lap; use_host_keymap'
    [[ $output == *"lap uses a br keyboard (br-abnt2). Switch this session to that layout"* ]]
}

@test "use_host_keymap: a dry run only says what the real run does" {
    sys 'HOST=lap DRY_RUN=1; use_host_keymap'
    [[ $output == *"lap uses a br-abnt2 keyboard; the real run switches the ISO to it"* ]]
    [ -z "$(calls '^loadkeys')" ]
}

# --- The age key ------------------------------------------------------------------

@test "get_age_keygen: the ISO's own, asked for once" {
    sys 'get_age_keygen; get_age_keygen; echo "$AGE_KEYGEN"'
    [ "$output" = age-keygen ]
    [ -z "$(calls '^nix')" ]
}

@test "get_age_keygen: fetched from the config's nixpkgs when the ISO has none" {
    HIDE=age-keygen sys 'get_age_keygen; echo "$AGE_KEYGEN"; "$AGE_KEYGEN" --version >/dev/null && echo works'
    [ "$status" -eq 0 ]
    [[ $output == *"Fetching age, to check the keys"* ]]
    [ "${lines[-2]}" = "$ROOTFS/nix/store/age/bin/age-keygen" ]
    [ "${lines[-1]}" = works ]
    [ "$(calls '^nix build')" = "nix build --no-link --print-out-paths --inputs-from $WORK/config nixpkgs#age" ]
}

@test "get_age_keygen: fails when it can't be fetched, or the build names no path" {
    fails nix-age 1
    HIDE=age-keygen sys 'get_age_keygen || echo "failed, keygen=[$AGE_KEYGEN]"'
    [ "${lines[-1]}" = 'failed, keygen=[]' ]
    echo 'true' >"$T/hook/nix-age"
    echo 'kind=nothing' >"$T/hook/nix-age"
    HIDE=age-keygen sys 'get_age_keygen || echo "failed, keygen=[$AGE_KEYGEN]"'
    [ "${lines[-1]}" = 'failed, keygen=[]' ]
}

@test "find_age_key: the key on the stick that the secrets are encrypted for" {
    age-keygen -o "$T/other-key.txt" 2>/dev/null
    sys 'KEY_FILES=("$T/other-key.txt${SEP}the stick → /other-key.txt" "$T/age-key.txt${SEP}the stick → /key.txt")
         find_age_key; echo "KEY=$AGE_KEY FROM=$AGE_KEY_FROM"; cat "$AGE_KEY"; stat -c %a "$AGE_KEY"'
    [ "$status" -eq 0 ]
    [[ $output == *"secrets/secrets.yaml is encrypted for age1"* ]]
    [[ $output == *"Found it: the stick → /key.txt"* ]]
    [[ $output == *"KEY=$WORK/age-key.txt FROM=the stick → /key.txt"* ]]
    [[ $output == *"# public key: $(age-keygen -y "$T/age-key.txt")"* ]]
    [ "${lines[-1]}" = 600 ]
}

@test "find_age_key: --age-key is tried first" {
    sys 'AGE_KEY_ARG=$T/age-key.txt; find_age_key; echo "FROM=$AGE_KEY_FROM"'
    [ "${lines[-1]}" = "FROM=$T/age-key.txt" ]
}

@test "find_age_key: a config with no encrypted secrets has no key to look for" {
    rm "$WORK/config/secrets/secrets.yaml"
    sys 'find_age_key; echo "KEY=[$AGE_KEY]"'
    [[ $output == *"No age-encrypted secrets/secrets.yaml, so no key to look for."* ]]
    [ "${lines[-1]}" = 'KEY=[]' ]
}

@test "find_age_key: no key found: a path can be typed, or Enter installs without the secrets" {
    age-keygen -o "$T/other-key.txt" 2>/dev/null
    ANSWERS=$'/nowhere\n'"$T/other-key.txt"$'\n'"$T/age-key.txt"$'\n' sys 'find_age_key; echo "FROM=$AGE_KEY_FROM"'
    [[ $output == *"No age key on the drives searched."* ]]
    [ "$(grep -c "That's not it." <<<"$output")" -eq 2 ]
    [ "${lines[-1]}" = "FROM=$T/age-key.txt" ]
    ANSWERS='' sys 'find_age_key; echo "KEY=[$AGE_KEY]"'
    [[ $output == *"Installing without system/secrets.nix and the modules that need it."* ]]
    [ "${lines[-1]}" = 'KEY=[]' ]
}

@test "find_age_key: keys found, but none of them the one" {
    age-keygen -o "$T/other-key.txt" 2>/dev/null
    printf 'AGE-SECRET-KEY-1NOTAKEY\r\n' >"$T/garbage.txt"
    ANSWERS='' sys 'KEY_FILES=("$T/other-key.txt${SEP}stick → /other-key.txt" "$T/garbage.txt${SEP}stick → /garbage.txt" "$T/gone${SEP}stick → /gone")
        find_age_key'
    [[ $output == *"None of the age keys found is the one for that. Checked:"* ]]
    [[ $output == *"      stick → /other-key.txt"* ]]
    [[ $output == *"      stick → /gone"* ]]
}

@test "find_age_key: keys found, but no age-keygen to check them with" {
    fails nix-age 1 1
    ANSWERS=$'/some/path\n\n' HIDE=age-keygen sys 'KEY_FILES=("$T/age-key.txt${SEP}stick → /key.txt"); find_age_key'
    [[ $output == *"Couldn't get age-keygen to check the keys found."* ]]
    [[ $output == *"That's not it."* ]]
}

# --- Someone's own tokens -------------------------------------------------------

@test "find_personal_secrets: the stick's personal-secrets/, taken to RAM without Windows line endings" {
    mkdir -p "$T/stick/nixos" "$T/stick/personal-secrets"
    printf 'TOKEN=abc\r\n' >"$T/stick/personal-secrets/env"
    printf '  \n\n' >"$T/stick/personal-secrets/npmrc"
    sys 'SOURCE_DIR=$T/stick/nixos; find_personal_secrets; echo "DIR=$PERSONAL_DIR FOUND=$PERSONAL_FOUND"'
    [[ $output == *"Found on the stick, in personal-secrets/: env."* ]]
    [ "${lines[-1]}" = "DIR=$WORK/personal-secrets FOUND=env" ]
    [ "$(cat "$WORK/personal-secrets/env")" = 'TOKEN=abc' ]
    [ "$(stat -c %a "$WORK/personal-secrets")" = 700 ]
    [ ! -e "$WORK/personal-secrets/npmrc" ]
}

@test "find_personal_secrets: both files; none; no folder at all" {
    mkdir -p "$T/stick/nixos" "$T/stick/personal-secrets"
    echo 'TOKEN=abc' >"$T/stick/personal-secrets/env"
    echo '//registry/:_authToken=x' >"$T/stick/personal-secrets/npmrc"
    sys 'SOURCE_DIR=$T/stick/nixos; find_personal_secrets; echo "FOUND=$PERSONAL_FOUND"'
    [ "${lines[-1]}" = 'FOUND=env, npmrc' ]
    : >"$T/stick/personal-secrets/env"
    : >"$T/stick/personal-secrets/npmrc"
    sys 'SOURCE_DIR=$T/stick/nixos; find_personal_secrets; echo "DIR=[$PERSONAL_DIR] FOUND=[$PERSONAL_FOUND]"'
    [ "$output" = 'DIR=[] FOUND=[]' ]
    sys 'SOURCE_DIR=$T/elsewhere/nixos; find_personal_secrets; echo "DIR=[$PERSONAL_DIR]"'
    [ "$output" = 'DIR=[]' ]
}

@test "carry_personal_secrets: into the new home, for the user only" {
    mkdir -p "$WORK/personal-secrets" "$TARGET/etc" "$TARGET/home/tester"
    echo 'TOKEN=abc' >"$WORK/personal-secrets/env"
    echo "tester:x:$(id -u):$(id -g)::/home/tester:/bin/sh" >"$TARGET/etc/passwd"
    sys 'USERNAME=tester PERSONAL_DIR=$WORK/personal-secrets PERSONAL_FOUND=env; carry_personal_secrets'
    [ "$status" -eq 0 ]
    [[ $output == *"/home/tester/.config/sops/incoming: the tokens from the stick (env). After the first login: secrets init"* ]]
    [ "$(cat "$TARGET/home/tester/.config/sops/incoming/env")" = 'TOKEN=abc' ]
    [ "$(stat -c %a "$TARGET/home/tester/.config/sops/incoming/env")" = 600 ]
    [ "$(stat -c %a "$TARGET/home/tester/.config/sops/incoming")" = 700 ]
    [ ! -e "$WORK/personal-secrets" ]
}

@test "carry_personal_secrets: nothing to carry; and no home to carry them to" {
    sys 'USERNAME=tester; carry_personal_secrets; echo "rc=$?"'
    [ "$output" = "rc=0" ]
    mkdir -p "$WORK/personal-secrets" "$TARGET/etc"
    echo 'TOKEN=abc' >"$WORK/personal-secrets/env"
    echo 'root:x:0:0::/root:/bin/sh' >"$TARGET/etc/passwd"
    sys 'USERNAME=tester PERSONAL_DIR=$WORK/personal-secrets PERSONAL_FOUND=env; carry_personal_secrets'
    [[ $output == *"No home for tester in the new system: the tokens from the stick (env) weren't carried over."* ]]
    [ -f "$WORK/personal-secrets/env" ]
}

# --- hardware-configuration.nix ---------------------------------------------------

generated() {
    cat >"$T/out/nixos-generate-config" <<'NIX'
# Do not modify this file!
{ config, lib, ... }:

{
  # A comment of the generator's.
  boot.initrd.availableKernelModules = [ "nvme" "xhci_pci" ];


  networking.useDHCP = lib.mkDefault true;
  networking.interfaces.eth0.useDHCP = true;
  hardware.cpu.amd.updateMicrocode = true;
}
NIX
}

@test "check_hardware_config: a placeholder is replaced with what's detected, minus comments and networking" {
    generated
    sys 'HOST=desk; check_hardware_config; echo "STATUS=$HW_STATUS"'
    [ "$status" -eq 0 ]
    [[ $output == *"hosts/desk/hardware-configuration.nix: generated for this machine."* ]]
    [ "${lines[-1]}" = 'STATUS=generated for this machine' ]
    f=$WORK/config/hosts/desk/hardware-configuration.nix
    [ "$(head -n 1 "$f")" = '# Generated by `nixos-generate-config` for this machine: initrd kernel' ]
    grep -q 'availableKernelModules' "$f"
    ! grep -qE 'networking|Do not modify|of the generator' "$f"
    [ "$(calls '^nixos-generate-config')" = "nixos-generate-config --no-filesystems --show-hardware-config --root $WORK/empty-root" ]
}

@test "check_hardware_config: a new machine has nothing to compare against" {
    generated
    rm "$WORK/config/hosts/desk/hardware-configuration.nix"
    sys 'HOST=desk; check_hardware_config; echo "STATUS=$HW_STATUS"'
    [ "${lines[-1]}" = 'STATUS=generated for this machine' ]
    [ -f "$WORK/config/hosts/desk/hardware-configuration.nix" ]
}

@test "check_hardware_config: the committed one matches, comments and spacing aside" {
    generated
    printf '{ config, lib, ... }:\n{\n    boot.initrd.availableKernelModules = [ "nvme" "xhci_pci" ]; # mine\n  hardware.cpu.amd.updateMicrocode = true;\n}\n' \
        >"$WORK/config/hosts/desk/hardware-configuration.nix"
    sys 'HOST=desk; check_hardware_config; echo "STATUS=$HW_STATUS"'
    [[ $output == *"hosts/desk/hardware-configuration.nix matches this machine."* ]]
    [ "${lines[-1]}" = 'STATUS=matches this machine' ]
}

@test "check_hardware_config: one that differs is shown, and replaced or kept" {
    generated
    f=$WORK/config/hosts/desk/hardware-configuration.nix
    printf '{ ... }:\n{\n  boot.initrd.availableKernelModules = [ "ahci" ];\n}\n' >"$f"
    ANSWERS='n' sys 'HOST=desk; check_hardware_config; echo "STATUS=$HW_STATUS"'
    [[ $output == *"This machine differs from hosts/desk/hardware-configuration.nix:"* ]]
    [[ $output == *'      -  boot.initrd.availableKernelModules = [ "ahci" ];'* ]]
    [ "${lines[-1]}" = 'STATUS=kept the committed one (differs from this machine)' ]
    grep -q ahci "$f"
    ANSWERS='' sys 'HOST=desk; check_hardware_config; echo "STATUS=$HW_STATUS"'
    [ "${lines[-1]}" = 'STATUS=regenerated for this machine' ]
    grep -q nvme "$f"
}

@test "check_hardware_config: when the hardware can't be detected, the committed one is kept, and there has to be one" {
    fails nixos-generate-config 1
    sys 'HOST=desk; check_hardware_config; echo "STATUS=$HW_STATUS"'
    [[ $output == *"Couldn't detect the hardware (nixos-generate-config); keeping hosts/desk/hardware-configuration.nix."* ]]
    [ "${lines[-1]}" = 'STATUS=not checked' ]
    rm "$WORK/config/hosts/desk/hardware-configuration.nix"
    HIDE=nixos-generate-config sys 'HOST=desk; check_hardware_config'
    [ "$status" -eq 1 ]
    [[ $output == *"and hosts/desk/hardware-configuration.nix doesn't exist yet: create it by hand."* ]]
}

# --- hardware_notes ------------------------------------------------------------------

connector() { mkdir -p "$ROOTFS/sys/class/drm/$1" && echo "$2" >"$ROOTFS/sys/class/drm/$1/status"; }

@test "hardware_notes: a monitor the machine's settings name that isn't connected" {
    connector card1-DP-1 connected
    connector card1-DP-2 connected
    connector card1-HDMI-A-1 disconnected
    sys 'HOST=desk; hardware_notes; printf "%s\n" "${NOTES[@]}"'
    [ "$output" = "hosts/desk/variables.nix expects monitor output(s) HDMI-A-1, but what's connected is DP-1 DP-2. Hyprland lays out unknown outputs automatically; fix the names in its monitors after the first boot." ]
}

@test "hardware_notes: nothing to say when they're all there, nothing is connected, or the settings can't be read" {
    sys 'HOST=desk; hardware_notes; echo "notes=${#NOTES[@]}"'
    [ "$output" = 'notes=0' ]
    connector card1-eDP-1 connected
    sys 'HOST=lap; hardware_notes; echo "notes=${#NOTES[@]}"'
    [ "$output" = 'notes=0' ]
    echo BROKEN >>"$WORK/config/hosts/lap/variables.nix"
    sys 'HOST=lap; hardware_notes; echo "notes=${#NOTES[@]}"'
    [ "$output" = 'notes=0' ]
}
