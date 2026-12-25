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
    # From the OS's variables, the config's and the machine's.
    [[ $(calls '^nix eval' | head -n 1) == "nix eval --impure --raw --expr let os = $OS_DIR; root = $WORK/config; host = $WORK/config/hosts/lap; "*'; in v.cpu' ]]
}

@test "host_eval: what the OS sets for every machine, unless the config or the machine says otherwise" {
    sys 'HOST=lap; host_eval "if v.isLaptop then \"true\" else \"false\""; vars_eval "$OS_DIR/hosts/example" v.disk'
    [ "$output" = "true/dev/disk/by-id/example" ]
    printf '{\n  disk = "/dev/disk/by-id/shared";\n}\n' >"$WORK/config/variables.nix"
    sed -i '/^  disk = /d' "$WORK/config/hosts/lap/variables.nix"
    sys 'HOST=lap; host_eval v.disk; HOST=desk; host_eval v.disk'
    [ "$output" = "/dev/disk/by-id/shared/dev/disk/by-id/nvme-OLD_DISK" ]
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

@test "choose_host: a --host that isn't in hosts/, and one that doesn't evaluate" {
    sys 'HOST_ARG=nope; choose_host'
    [ "$status" -eq 1 ]
    [[ $output == *"--host nope: there's no hosts/nope/variables.nix."* ]]
    echo BROKEN >>"$WORK/config/hosts/lap/variables.nix"
    sys 'HOST_ARG=lap; choose_host'
    [ "$status" -eq 1 ]
    [[ $output == *"hosts/lap/variables.nix doesn't evaluate"* ]]
}

@test "choose_host: a config with no machines yet goes straight to a new one, from the OS's standard settings" {
    rm -r "$WORK/config/hosts" "$WORK/config/user.json"
    mkdir "$WORK/config/hosts"
    ANSWERS=$'Bad_Name\nbox\n' sys 'choose_host; echo "HOST=$HOST NEW=$NEW_HOST"'
    [ "$status" -eq 0 ]
    [[ $output == *"This config has no machines yet: this is its first."* ]]
    [[ $output == *"Not a valid hostname."* ]]
    [[ $output == *"hosts/box: new, starting from SuccubiOS's standard settings."* ]]
    [[ $output != *"Start from which settings"* ]]
    [ "${lines[-1]}" = 'HOST=box NEW=1' ]
    [ "$(head -n 2 "$WORK/config/hosts/box/variables.nix")" = $'# box: set up by fresh-install.sh, from SuccubiOS\'s standard settings.\n{' ]
    diff <(tail -n +3 "$OS_DIR/hosts/example/variables.nix") <(tail -n +2 "$WORK/config/hosts/box/variables.nix")
    # Who uses it, to start with: the standard machine's user.
    cmp "$OS_DIR/hosts/example/user.json" "$WORK/config/hosts/box/user.json"
    [[ $output == *"box: desktop, amd CPU, GPUs: amd, keyboard: us"* ]]
}

@test "choose_host: --host names the new machine of a config with none, and has to be a hostname" {
    rm -r "$WORK/config/hosts" "$WORK/config/user.json"
    mkdir "$WORK/config/hosts"
    sys 'HOST_ARG=box; choose_host; echo "HOST=$HOST NEW=$NEW_HOST"'
    [ "$status" -eq 0 ]
    [ "${lines[-1]}" = 'HOST=box NEW=1' ]
    rm -r "$WORK/config/hosts/box"
    sys 'HOST_ARG=Bad_Name; choose_host'
    [ "$status" -eq 1 ]
    [[ $output == *"--host Bad_Name: Not a valid hostname."* ]]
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
    [[ $output == *" 3) a new machine"* ]]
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
    # The config says who uses its machines: the new one has no user of its own yet.
    [ ! -e "$WORK/config/hosts/new-box/user.json" ]
}

@test "pick_host: a new machine can start from the OS's standard settings instead of another's" {
    ANSWERS=$'3\nnew-box\n3\n' detected 1 intel intel 'pick_host; echo "HOST=$HOST"'
    [ "$status" -eq 0 ]
    [[ $output == *"  1) desk's"* ]]
    [[ $output == *"  3) SuccubiOS's standard settings"* ]]
    [[ $output == *"hosts/new-box: new, starting from SuccubiOS's standard settings."* ]]
    grep -qF 'disk = "/dev/disk/by-id/example";' "$WORK/config/hosts/new-box/variables.nix"
    [ ! -e "$WORK/config/hosts/new-box/user.json" ]
}

# --- choose_user --------------------------------------------------------------

own=hosts/desk/user.json
user='echo "USER=$USERNAME|$FULL_NAME|$TIME_ZONE|$LOCALE"'

@test "choose_user: who it's for is shown, and Enter keeps it on a machine already in hosts/" {
    ANSWERS='' sys "HOST=desk; choose_user; $user"
    [ "$status" -eq 0 ]
    [[ $output == *"==> Who uses this machine"* ]]
    [[ $output == *"    Username   tester
    Name       Tester
    Time zone  Europe/Lisbon
    Language   en_US.UTF-8
    The language isn't asked: only English (United States) is supported at the moment."* ]]
    [ "${lines[-1]}" = 'USER=tester|Tester|Europe/Lisbon|en_US.UTF-8' ]
    [ ! -e "$WORK/config/$own" ]
}

@test "choose_user: a no asks for each but the language, and they become the machine's own user.json" {
    ANSWERS=$'n\nmaria\nMaria Silva\nAmerica/Sao_Paulo' sys "HOST=desk; choose_user; $user"
    [ "$status" -eq 0 ]
    [[ $output == *"Enter keeps what's in the brackets."* ]]
    [ "$(cat "$WORK/config/$own")" = '{
  "username": "maria",
  "userDescription": "Maria Silva",
  "timeZone": "America/Sao_Paulo",
  "defaultLocale": "en_US.UTF-8"
}' ]
    [ "${lines[-2]}" = "    hosts/desk/user.json: maria (Maria Silva), America/Sao_Paulo, en_US.UTF-8." ]
    [ "${lines[-1]}" = 'USER=maria|Maria Silva|America/Sao_Paulo|en_US.UTF-8' ]
    [[ $output != *"!!"* ]]
    # The shared file is the owner's, and stays as it came; nothing is left behind.
    [ "$(jq -r .username "$WORK/config/user.json")" = tester ]
    [ ! -e "$WORK/user.json" ]
}

@test "choose_user: a new machine is asked by default; a yes keeps the shared user" {
    ANSWERS=$'\nmaria\nMaria\nAsia/Tokyo' sys "HOST=desk NEW_HOST=1; choose_user; $user"
    [ "${lines[-1]}" = 'USER=maria|Maria|Asia/Tokyo|en_US.UTF-8' ]
    rm "$WORK/config/$own"
    ANSWERS='y' sys "HOST=desk NEW_HOST=1; choose_user; $user"
    [ "${lines[-1]}" = 'USER=tester|Tester|Europe/Lisbon|en_US.UTF-8' ]
    [ ! -e "$WORK/config/$own" ]
}

@test "choose_user: Enter at each keeps what's there, written down for this machine" {
    ANSWERS=$'n\n\n\n' sys "HOST=desk; choose_user; $user"
    [ "$status" -eq 0 ]
    [ "$(jq -c . "$WORK/config/$own")" = '{"username":"tester","userDescription":"Tester","timeZone":"Europe/Lisbon","defaultLocale":"en_US.UTF-8"}' ]
}

@test "choose_user: a username that isn't one is asked again" {
    ANSWERS=$'n\nMaria\n1maria\nma ria\nma.ria\nroot\n'"$(printf 'a%.0s' {1..33})"$'\n_m-1\n\n\n' sys "HOST=desk; choose_user; $user"
    [ "$status" -eq 0 ]
    [ "$(grep -c 'A username starts with a lowercase letter' <<<"$output")" -eq 5 ]
    [ "$(grep -c "root is the administrator's account" <<<"$output")" -eq 1 ]
    [ "${lines[-1]}" = 'USER=_m-1|Tester|Europe/Lisbon|en_US.UTF-8' ]
}

@test "choose_user: 32 characters is as long as a username gets" {
    name=$(printf 'a%.0s' {1..32})
    ANSWERS=$'n\n'"$name"$'\n\n\n' sys "HOST=desk; choose_user; $user"
    [ "${lines[-1]}" = "USER=$name|Tester|Europe/Lisbon|en_US.UTF-8" ]
    [[ $output != *"A username starts"* ]]
}

@test "choose_user: a name can't be empty, too long, or have a colon or a tab" {
    jq '.userDescription = ""' "$WORK/config/user.json" >"$T/user.json" && mv "$T/user.json" "$WORK/config/user.json"
    ANSWERS=$'n\n\n\na:b\na\tb\n'"$(printf 'x%.0s' {1..101})"$'\n'"$(printf 'x%.0s' {1..100})"$'\n\n' sys "HOST=desk; choose_user; $user"
    [ "$status" -eq 0 ]
    [ "$(grep -c 'A name of 1 to 100 characters, without a colon.' <<<"$output")" -eq 4 ]
    [ "$(jq -r '.userDescription | length' "$WORK/config/$own")" = 100 ]
}

@test "choose_user: a name with quotes, a backslash and accents is still JSON" {
    ANSWERS=$'n\n\nJoão "Jão" d\'Ávila \\ Souza\n\n' sys "HOST=desk; choose_user; $user"
    [ "$status" -eq 0 ]
    [ "$(jq -r .userDescription "$WORK/config/$own")" = 'João "Jão" d'"'"'Ávila \ Souza' ]
    [ "${lines[-1]}" = 'USER=tester|João "Jão" d'"'"'Ávila \ Souza|Europe/Lisbon|en_US.UTF-8' ]
    [[ $output != *"!!"* ]]
}

@test "choose_user: a time zone that isn't one is asked again, with the ones close to it" {
    ANSWERS=$'n\n\n\nLisbon\nbrasil/sao paulo\nMars/Olympus\nEurope/Lisbo\nBrazil/East\n' sys "HOST=desk; choose_user; $user"
    [ "$status" -eq 0 ]
    [[ $output == *"!!  'Lisbon' isn't a time zone. Close to it: Europe/Lisbon"* ]]
    [[ $output == *"!!  'brasil/sao paulo' isn't a time zone. Close to it: America/Sao_Paulo"* ]]
    [[ $output == *"!!  'Mars/Olympus' isn't a time zone."$'\n'* ]]
    [[ $output == *"!!  'Europe/Lisbo' isn't a time zone. Close to it: Europe/Lisbon"* ]]
    # An older name for a zone is one too.
    [ "${lines[-1]}" = 'USER=tester|Tester|Brazil/East|en_US.UTF-8' ]
}

@test "choose_user: at most 8 close ones" {
    printf 'Z Zone/Town%s 0 - UTC\n' {1..12} >>"$ROOTFS/etc/zoneinfo/tzdata.zi"
    ANSWERS=$'n\n\n\ntown\n\n' sys "HOST=desk; choose_user"
    [ "$status" -eq 0 ]
    [ "$(grep "'town' isn't a time zone" <<<"$output" | grep -o 'Zone/Town[0-9]*' | wc -l)" -eq 8 ]
}

@test "choose_user: an ISO with no list of time zones takes what's written like one" {
    rm "$ROOTFS/etc/zoneinfo/tzdata.zi"
    ANSWERS=$'n\n\n\nSao Paulo\n/Europe\nEurope/\nMars/Olympus_Mons/Base-1\n' sys "HOST=desk; choose_user; $user"
    [ "$status" -eq 0 ]
    [ "$(grep -c 'A time zone is written like America/Sao_Paulo.' <<<"$output")" -eq 3 ]
    [ "${lines[-1]}" = 'USER=tester|Tester|Mars/Olympus_Mons/Base-1|en_US.UTF-8' ]
}

@test "choose_user: the language isn't asked: what's typed after the time zone isn't taken for one" {
    # Only English (United States) is supported so far.
    ANSWERS=$'n\n\n\n\npt_BR\n' sys "HOST=desk; choose_user; $user"
    [ "$status" -eq 0 ]
    [[ $output == *"The language isn't asked: only English (United States) is supported at the moment."* ]]
    [[ $output != *"!!"* ]]
    [ "$(jq -r .defaultLocale "$WORK/config/$own")" = en_US.UTF-8 ]
    [ "${lines[-1]}" = 'USER=tester|Tester|Europe/Lisbon|en_US.UTF-8' ]
}

@test "choose_user: the language isn't asked on a machine whose config has another, which it keeps" {
    jq '.defaultLocale = "pt_BR.UTF-8"' "$WORK/config/user.json" >"$T/user.json" && mv "$T/user.json" "$WORK/config/user.json"
    ANSWERS=$'n\nmaria\n\n\nde_DE\n' sys "HOST=desk; choose_user; $user"
    [ "$status" -eq 0 ]
    [[ $output == *"    Language   pt_BR.UTF-8"* ]]
    [ "${lines[-1]}" = 'USER=maria|Tester|Europe/Lisbon|pt_BR.UTF-8' ]
}

# An answers file's language is taken ($1), with the rest as the files have
# it: nobody is there to ask, so one that isn't accepted stops the install.
given_language() { sys "HOST=desk UNATTENDED=1; GIVEN[user.locale]=\$1; choose_user; $user" "$1"; }

@test "choose_user: an answers file's language is completed, and one that isn't there stops the install" {
    given_language pt_BR
    [ "$status" -eq 0 ]
    [[ $output != *"The language isn't asked"* ]]
    [ "${lines[-1]}" = 'USER=tester|Tester|Europe/Lisbon|pt_BR.UTF-8' ]

    for language in pt portuguese pt_BR.ISO-8859-1 ca_ES@valencia C; do
        rm -rf "$WORK/asked" "$WORK/config/$own"
        given_language "$language"
        [ "$status" -eq 1 ]
        [[ $output == *"isn't a language this can install."* ]]
        [ "${lines[-1]}" = '!!  The answers file'"'"'s "user.locale" wasn'"'"'t accepted (above), and nobody is here to ask.' ]
        [ ! -e "$WORK/config/$own" ]
    done
    rm -rf "$WORK/asked"
    given_language pt
    [[ $output == *"!!  'pt.UTF-8' isn't a language this can install. Close to it: pt_BR.UTF-8 pt_PT.UTF-8"* ]]
    rm -rf "$WORK/asked"
    given_language pt_BR.ISO-8859-1
    [[ $output == *"!!  'pt_BR.ISO-8859-1' isn't a language this can install. Close to it: pt_BR.UTF-8"* ]]
}

@test "choose_user: where glibc's languages can't be found, an answers file's is taken when written like one" {
    # No libc among what's loaded; then none at all; then one with no
    # languages next to it.
    echo '7ffc-7ffd rw-p 00000000 00:00 0    [stack]' >"$ROOTFS/proc/self/maps"
    for language in portuguese pt_br PT_BR xx_YY.utf8; do
        rm -rf "$WORK/asked"
        given_language "$language"
        [ "$status" -eq 1 ]
        [[ $output == *"A language is written like pt_BR: the language, then the country."* ]]
    done
    rm -rf "$WORK/asked"
    given_language xx_YY
    [ "${lines[-1]}" = 'USER=tester|Tester|Europe/Lisbon|xx_YY.UTF-8' ]

    rm -rf "$WORK/asked" "$WORK/config/$own" "$ROOTFS/proc/self/maps"
    given_language xx_YY
    [ "${lines[-1]}" = 'USER=tester|Tester|Europe/Lisbon|xx_YY.UTF-8' ]

    rm -rf "$WORK/asked" "$WORK/config/$own"
    echo "7f00-7f01 r-xp 00000000 00:1b 123    $ROOTFS/nix/store/other/lib/libc.so.6" >"$ROOTFS/proc/self/maps"
    given_language xx_YY
    [ "${lines[-1]}" = 'USER=tester|Tester|Europe/Lisbon|xx_YY.UTF-8' ]
}

@test "choose_user: a machine with a user.json of its own starts from it, and keeps what else it says" {
    echo '{ "username": "maria", "timeZone": "Asia/Tokyo", "sshAuthorizedKeys": [ "ssh-ed25519 AAAAhers maria@pc" ] }' >"$WORK/config/$own"
    ANSWERS='' sys "HOST=desk; choose_user; $user"
    [ "${lines[-1]}" = 'USER=maria|Tester|Asia/Tokyo|en_US.UTF-8' ]
    ANSWERS=$'n\n\nMaria\nEurope/Paris\n' sys "HOST=desk; choose_user; $user"
    [ "$status" -eq 0 ]
    [ "${lines[-1]}" = 'USER=maria|Maria|Europe/Paris|en_US.UTF-8' ]
    [ "$(jq -cS . "$WORK/config/$own")" = '{"defaultLocale":"en_US.UTF-8","sshAuthorizedKeys":["ssh-ed25519 AAAAhers maria@pc"],"timeZone":"Europe/Paris","userDescription":"Maria","username":"maria"}' ]
    [ "$(calls '^nix eval --impure --json')" = "nix eval --impure --json --expr builtins.fromJSON (builtins.readFile $WORK/config/$own) // builtins.fromJSON (builtins.readFile $WORK/user.json)" ]
    [ ! -e "$WORK/user.json" ]
}

@test "choose_user: answers that can't be added to the machine's file are left to do by hand" {
    echo '{ "sshAuthorizedKeys": [ ] }' >"$WORK/config/$own"
    fails nix-merge 1
    ANSWERS=$'n\nmaria\n\n\n' sys "HOST=desk; choose_user"
    [ "$status" -eq 1 ]
    [ "${lines[-1]}" = "!!  Couldn't add them to hosts/desk/user.json; put them there by hand (they're in $WORK/user.json)." ]
    [ "$(cat "$WORK/config/$own")" = '{ "sshAuthorizedKeys": [ ] }' ]
    [ "$(jq -r .username "$WORK/user.json")" = maria ]
}

@test "choose_user: what the machine's variables.nix sets itself is what's installed, and said" {
    sed -i 's/^  disk = .*/&\n  timeZone = "Etc\/UTC";/' "$WORK/config/hosts/desk/variables.nix"
    ANSWERS=$'n\nmaria\n\nAsia/Tokyo\n' sys "HOST=desk; choose_user; $user"
    [ "$status" -eq 0 ]
    [[ $output == *"!!  hosts/desk/variables.nix sets some of these itself, and what it says is what's installed."* ]]
    [ "${lines[-2]}" = "    hosts/desk/user.json: maria (Tester), Etc/UTC, en_US.UTF-8." ]
    [ "${lines[-1]}" = 'USER=maria|Tester|Etc/UTC|en_US.UTF-8' ]
}

@test "choose_user: each of the three typed is checked against what was typed" {
    local line
    for line in 'username = "other"' 'userDescription = "Other"' 'timeZone = "Europe/Paris"'; do
        config
        sed -i "s|^  disk = .*|&\n  $line;|" "$WORK/config/hosts/desk/variables.nix"
        ANSWERS=$'n\nmaria\nMaria\nAsia/Tokyo' sys "HOST=desk; choose_user"
        [[ $output == *"sets some of these itself"* ]]
    done
}

@test "choose_user: a language variables.nix sets is the one kept, with nothing to warn about" {
    sed -i 's/^  disk = .*/&\n  defaultLocale = "de_DE.UTF-8";/' "$WORK/config/hosts/desk/variables.nix"
    ANSWERS=$'n\nmaria\nMaria\nAsia/Tokyo' sys "HOST=desk; choose_user; $user"
    [ "$status" -eq 0 ]
    [[ $output != *"sets some of these itself"* ]]
    [ "${lines[-1]}" = 'USER=maria|Maria|Asia/Tokyo|de_DE.UTF-8' ]
}

@test "choose_user: an answers file's language is checked against what variables.nix sets" {
    sed -i 's/^  disk = .*/&\n  defaultLocale = "de_DE.UTF-8";/' "$WORK/config/hosts/desk/variables.nix"
    given_language pt_BR
    [[ $output == *"sets some of these itself"* ]]
    [ "${lines[-1]}" = 'USER=tester|Tester|Europe/Lisbon|de_DE.UTF-8' ]
}

@test "choose_user: a user.json without one of the four stops it" {
    jq 'del(.timeZone)' "$WORK/config/user.json" >"$T/user.json" && mv "$T/user.json" "$WORK/config/user.json"
    ANSWERS='' sys "HOST=desk; choose_user"
    [ "$status" -eq 1 ]
    [ "${lines[-1]}" = "!!  Couldn't read who uses desk (username, userDescription, timeZone, defaultLocale) from user.json." ]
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

@test "get_age_keygen: fetched from the OS's nixpkgs when the ISO has none" {
    HIDE=age-keygen sys 'get_age_keygen; echo "$AGE_KEYGEN"; "$AGE_KEYGEN" --version >/dev/null && echo works'
    [ "$status" -eq 0 ]
    [[ $output == *"Fetching age, to check the keys"* ]]
    [ "${lines[-2]}" = "$ROOTFS/nix/store/age/bin/age-keygen" ]
    [ "${lines[-1]}" = works ]
    [ "$(calls '^nix build')" = "nix build --no-link --print-out-paths --inputs-from path:$OS_DIR nixpkgs#age" ]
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
    [[ $output == *"This config has no age-encrypted secrets/secrets.yaml, so no key to look for."* ]]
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
    mkdir -p "$T/stick/succubi-os" "$T/stick/personal-secrets"
    printf 'TOKEN=abc\r\n' >"$T/stick/personal-secrets/env"
    printf '  \n\n' >"$T/stick/personal-secrets/npmrc"
    sys 'SOURCE_DIR=$T/stick/succubi-os; find_personal_secrets; echo "DIR=$PERSONAL_DIR FOUND=$PERSONAL_FOUND"'
    [[ $output == *"Found on the stick, in personal-secrets/: env."* ]]
    [ "${lines[-1]}" = "DIR=$WORK/personal-secrets FOUND=env" ]
    [ "$(cat "$WORK/personal-secrets/env")" = 'TOKEN=abc' ]
    [ "$(stat -c %a "$WORK/personal-secrets")" = 700 ]
    [ ! -e "$WORK/personal-secrets/npmrc" ]
}

@test "find_personal_secrets: both files; none; no folder at all" {
    mkdir -p "$T/stick/succubi-os" "$T/stick/personal-secrets"
    echo 'TOKEN=abc' >"$T/stick/personal-secrets/env"
    echo '//registry/:_authToken=x' >"$T/stick/personal-secrets/npmrc"
    sys 'SOURCE_DIR=$T/stick/succubi-os; find_personal_secrets; echo "FOUND=$PERSONAL_FOUND"'
    [ "${lines[-1]}" = 'FOUND=env, npmrc' ]
    : >"$T/stick/personal-secrets/env"
    : >"$T/stick/personal-secrets/npmrc"
    sys 'SOURCE_DIR=$T/stick/succubi-os; find_personal_secrets; echo "DIR=[$PERSONAL_DIR] FOUND=[$PERSONAL_FOUND]"'
    [ "$output" = 'DIR=[] FOUND=[]' ]
    sys 'SOURCE_DIR=$T/elsewhere/succubi-os; find_personal_secrets; echo "DIR=[$PERSONAL_DIR]"'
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
