# The stand-ins for the commands fresh-install.sh runs on a machine: the
# ones that read its disks and mounts, and the ones that change it.
# system.bash (`fake_machine`) puts one executable per command in $STUBS,
# each of which sources this file and calls `fake NAME "$@"`.
#
# What the made-up machine has is in files under $T, which a test writes
# before it runs the installer:
#
#   $T/disks       one block device per line, fields separated by |:
#                  NAME|TYPE|PARENT|SIZE|BYTES|MODEL|TRAN|HOTPLUG|RM|FSTYPE|LABEL|MOUNTPOINT|PARTUUID
#   $T/mounts      what's mounted: TARGET|SOURCE|FSTYPE|OPTIONS|FS-OPTIONS
#   $T/devices/X/  the files on device /dev/X: `mount` copies them to the
#                  mount point, `umount` takes them away again
#
# And how each command behaves, for any of them:
#
#   $T/fail/NAME   exit statuses, one per line: the first call takes the
#                  first, and so on; after the last, calls succeed
#   $T/out/NAME    what it prints ($T/out/NAME.3: on its third call)
#   $T/hook/NAME   bash to run when it's called (the call's number is $call)
#
# Every call is written to $LOG/calls as "NAME ARGS".

# The call's number, counted in $T/count/NAME.
count_call() {
    mkdir -p "$T/count"
    call=$(($(cat "$T/count/$1" 2>/dev/null || echo 0) + 1))
    echo "$call" >"$T/count/$1"
}

# The status this call is to end with, taken off the top of $T/fail/NAME.
planned_status() {
    local file=$T/fail/$1 status=0
    if [[ -s $file ]]; then
        status=$(head -n 1 "$file")
        sed -i 1d "$file"
    fi
    return "$status"
}

planned_output() {
    if [[ -f $T/out/$1.$call ]]; then
        cat "$T/out/$1.$call"
    elif [[ -f $T/out/$1 ]]; then
        cat "$T/out/$1"
    fi
}

fake() {
    local name=$1 call status=0
    shift
    printf '%s %s\n' "$name" "$*" >>"$LOG/calls"
    count_call "$name"
    # shellcheck source=/dev/null
    if [[ -f $T/hook/$name ]]; then source "$T/hook/$name"; fi
    planned_status "$name" || status=$?
    if ((status)); then
        # What a failing command printed, if the test says.
        if [[ -f $T/out/$name.failed ]]; then cat "$T/out/$name.failed"; fi
        return "$status"
    fi
    if declare -F "fake_${name//[.-]/_}" >/dev/null; then
        "fake_${name//[.-]/_}" "$@"
    else
        planned_output "$name"
    fi
}

# --- Block devices ----------------------------------------------------

# lsblk, as far as the installer uses it: -o COLUMNS, an optional device,
# and the flags P (NAME="value" pairs), d (no partitions), s (the device
# and what it's on, instead of what's on it), b (sizes in bytes).
fake_lsblk() {
    local flags='' columns='NAME' device='' arg
    while (($#)); do
        arg=$1
        shift
        if [[ $arg == -* ]]; then
            flags+=${arg#-}
            if [[ $arg == *o ]]; then
                columns=$1
                shift
            fi
        else
            device=$arg
        fi
    done
    [[ -f $T/disks ]] || return 32
    if [[ -n $device ]] && ! grep -q "^$device|" "$T/disks"; then
        echo "lsblk: $device: not a block device" >&2
        return 32
    fi
    awk -F'|' -v flags="$flags" -v columns="$columns" -v device="$device" '
        { name[NR] = $1; parent[$1] = $3; row[$1] = $0 }
        function under(dev, top) { while (dev != "") { if (dev == top) return 1; dev = parent[dev] } return 0 }
        function value(dev, column,   field) {
            split(row[dev], field, "|")
            if (column == "NAME") return field[1]
            if (column == "TYPE") return field[2]
            if (column == "SIZE") return flags ~ /b/ ? field[5] : field[4]
            if (column == "MODEL") return field[6]
            if (column == "TRAN") return field[7]
            if (column == "HOTPLUG") return field[8]
            if (column == "RM") return field[9]
            if (column == "FSTYPE") return field[10]
            if (column == "LABEL") return field[11]
            if (column == "MOUNTPOINT" || column == "MOUNTPOINTS") return field[12]
            if (column == "PARTUUID") return field[13]
            return ""
        }
        function show(dev,   i, n, column, text, out) {
            n = split(columns, column, ",")
            out = ""
            for (i = 1; i <= n; i++) {
                text = value(dev, column[i])
                gsub(/ /, "\\x20", text)
                out = out (i > 1 ? " " : "") (flags ~ /P/ ? column[i] "=\"" text "\"" : text)
            }
            print out
        }
        END {
            if (flags ~ /s/) { for (dev = device; dev != ""; dev = parent[dev]) show(dev); exit }
            for (i = 1; i <= NR; i++) {
                dev = name[i]
                if (flags ~ /d/ ? (device != "" ? dev != device : parent[dev] != "") : (device != "" && !under(dev, device))) continue
                show(dev)
            }
        }
    ' "$T/disks"
}

# findmnt: -o COLUMN with -T PATH (the mount PATH is in), -M PATH or a bare
# PATH (the mount at PATH), or neither (every mount).
fake_findmnt() {
    local column=TARGET how=all path='' arg
    while (($#)); do
        arg=$1
        shift
        case $arg in
            -T) how=in path=$1 && shift ;;
            -M) how=at path=$1 && shift ;;
            -*o) column=$1 && shift ;;
            -*) ;;
            *) how=at path=$arg ;;
        esac
    done
    [[ -f $T/mounts ]] || return 1
    awk -F'|' -v column="$column" -v how="$how" -v path="$path" '
        BEGIN { split("TARGET SOURCE FSTYPE OPTIONS FS-OPTIONS", names, " "); for (i in names) index_of[names[i]] = i }
        how == "all" { print $index_of[column]; found = 1 }
        how == "at" && $1 == path { print $index_of[column]; found = 1 }
        how == "in" && (path == $1 || index(path, $1 "/") == 1) && length($1) > best { best = length($1); answer = $index_of[column] }
        END { if (how == "in" && best) { print answer; found = 1 } exit !found }
    ' "$T/mounts"
}

fake_mountpoint() {
    [[ -f $T/mounts ]] && grep -q "^${*: -1}|" "$T/mounts"
}

# mount [-t TYPE] [-o OPTIONS] DEVICE DIR. $MOUNT_FAIL: a pattern of the
# calls (their arguments) that fail.
fake_mount() {
    local fstype=auto options=rw source=${*: -2:1} target=${*: -1}
    if [[ -n ${MOUNT_FAIL-} && $* =~ $MOUNT_FAIL ]]; then return 32; fi
    while (($# > 2)); do
        case $1 in
            -t) fstype=$2 && shift ;;
            -o) options=$2 && shift ;;
        esac
        shift
    done
    if [[ -d $T/devices/${source##*/} ]]; then cp -a "$T/devices/${source##*/}/." "$target/"; fi
    echo "$target|$source|$fstype|$options|${options%%,*}" >>"$T/mounts"
}

# umount [-l] [-R] DIR. $UMOUNT_FAIL: a pattern of the calls that fail.
fake_umount() {
    local target=${*: -1}
    if [[ -n ${UMOUNT_FAIL-} && $* =~ $UMOUNT_FAIL ]]; then return 32; fi
    [[ -f $T/mounts ]] && grep -q "^$target\(|\|/\)" "$T/mounts" || return 32
    if [[ $* == *-R* ]]; then
        sed -i "\\#^$target\\(|\\|/\\)#d" "$T/mounts"
    else
        # Whatever a device's files were copied to goes with it.
        if grep -q "^$target|.*/dev/" "$T/mounts" && [[ -d $target ]]; then find "$target" -mindepth 1 -delete; fi
        sed -i "\\#^$target|#d" "$T/mounts"
    fi
}

# --- nix ----------------------------------------------------------------

# One line `NAME = VALUE;` of the machine's variables, prints VALUE: from
# its own variables.nix first, then its own user.json, then the config's
# variables.nix, then the user.json next to that one, then the OS's
# variables.nix. What's in a user.json is written the way Nix would.
nix_variable() {
    local line='' file
    for file in "$host_file" "${host_file%/*}/user.json" "$root_dir/variables.nix" "$root_dir/user.json" "$shared_file"; do
        [[ -f $file ]] || continue
        if [[ $file == *.json ]]; then
            line=$(jq -r --arg name "$1" 'select(has($name)) | .[$name]
                | "\($name) = \(if type == "array" then "[ \(map(tojson) | join(" ")) ]" else tojson end);"' "$file")
        else
            line=$(grep -hE "^[[:space:]]*$1 = .*;[[:space:]]*(#.*)?$" "$file" | head -n 1)
        fi
        [[ -z $line ]] || break
    done
    [[ -n $line ]] || return 1
    line=${line#*= }
    printf '%s\n' "${line%;*}"
}
nix_string() {
    local value
    value=$(nix_variable "$1") || return 1
    # The same string in Nix and in JSON (a name with a quote in it).
    jq -r . <<<"$value"
}
nix_list() { nix_variable "$1" | grep -oE '"[^"]*"' | tr -d '"' || true; }

# The expressions vars_eval asks for, answered from the variables.nix
# files (the OS's in OS_DIR, the config's in ROOT_DIR, the machine's in
# HOST_DIR) by reading their one-line settings. A file that has the word
# BROKEN in it doesn't evaluate.
nix_host_eval() {
    local shared_file=$1/variables.nix root_dir=$2 host_file=$3/variables.nix expr=$4 laptop variant model
    [[ -f $host_file && -f $shared_file ]] || return 1
    ! grep -q BROKEN "$host_file" || return 1
    laptop=$(nix_variable isLaptop) || return 1
    case $expr in
        'toString v.isLaptop') [[ $laptop != true ]] || printf 1 ;;
        'if v.isLaptop then "true" else "false"') printf '%s' "$laptop" ;;
        v.cpu) printf '%s' "$(nix_string cpu)" ;;
        'v.vendor or ""') printf '%s' "$(nix_string vendor || true)" ;;
        v.consoleKeyMap) printf '%s' "$(nix_string consoleKeyMap)" ;;
        v.disk) printf '%s' "$(nix_string disk)" ;;
        'toString (builtins.sort builtins.lessThan v.gpus)') nix_list gpus | sort | paste -sd' ' - | tr -d '\n' ;;
        'toString (builtins.length v.sshAuthorizedKeys)') nix_list sshAuthorizedKeys | grep -c . || true ;;
        'builtins.concatStringsSep "\n" v.sshAuthorizedKeys') nix_list sshAuthorizedKeys ;;
        'toString (map (m: m.output) v.monitors)')
            nix_variable monitors | grep -oE 'output = "[^"]*"' | cut -d'"' -f2 | paste -sd' ' - | tr -d '\n'
            ;;
        *v.disabledModules*)
            awk '/^[[:space:]]*disabledModules = \[/ { on = 1 } on { print } on && /\];/ { exit }' "$host_file" |
                sed 's/#.*//' | grep -oE '"[^"]+"' | tr -d '"' || true
            ;;
        *'then "1" else "0"'*)
            printf '%s %s %s' "$([[ $laptop == true ]] && echo 1 || echo 0)" "$(nix_string cpu)" \
                "$(nix_list gpus | sort | paste -sd' ' -)"
            ;;
        *'then "laptop" else "desktop"'*)
            variant=$(nix_string keyboardVariant || true) model=$(nix_string keyboardModel || true)
            printf '%s, %s CPU, GPUs: %s, keyboard: %s%s%s' "$([[ $laptop == true ]] && echo laptop || echo desktop)" \
                "$(nix_string cpu)" "$(nix_list gpus | paste -sd' ' -)" "$(nix_string keyboardLayout)" \
                "${variant:+ $variant}" "${model:+ ($model)}"
            ;;
        'builtins.concatStringsSep "\n" [ v.username v.userDescription v.timeZone v.defaultLocale ]')
            nix_string username && nix_string userDescription && nix_string timeZone && nix_string defaultLocale
            ;;
        v.keyboardLayout | v.keyboardVariant | v.keyboardModel) printf '%s' "$(nix_string "${expr#v.}" || true)" ;;
        'builtins.toJSON {'*)
            # --describe's question: the machine as one JSON object.
            jq -cn --argjson isLaptop "$laptop" --arg cpu "$(nix_string cpu)" --arg disk "$(nix_string disk)" \
                --arg gpus "$(nix_list gpus)" --arg disabledModules "$(nix_host_eval "$1" "$2" "$3" v.disabledModules)" \
                --arg keys "$(nix_list sshAuthorizedKeys)" --arg username "$(nix_string username)" \
                --arg userDescription "$(nix_string userDescription)" --arg timeZone "$(nix_string timeZone)" \
                --arg defaultLocale "$(nix_string defaultLocale)" --arg consoleKeyMap "$(nix_string consoleKeyMap)" \
                --arg keyboardLayout "$(nix_string keyboardLayout)" --arg keyboardVariant "$(nix_string keyboardVariant || true)" \
                --arg keyboardModel "$(nix_string keyboardModel || true)" \
                'def lines: split("\n") | map(select(. != ""));
                 { $isLaptop, $cpu, gpus: ($gpus | lines), $username, $userDescription, $timeZone, $defaultLocale, $disk,
                   disabledModules: ($disabledModules | lines), $consoleKeyMap, $keyboardLayout, $keyboardVariant,
                   $keyboardModel, sshAuthorizedKeys: ($keys | lines) }'
            ;;
        v.keyboardLayout*)
            variant=$(nix_string keyboardVariant || true)
            printf '%s%s' "$(nix_string keyboardLayout)" "${variant:+ $variant}"
            ;;
        *) return 1 ;;
    esac
}

# nix, for what the installer asks of it. Each kind of call has its own
# name for $T/fail and $T/hook: nix-host (a machine's variables), nix-merge
# (one JSON file over another), nix-inputs, nix-fetch, nix-lock (the
# flake.lock that pins the OS), nix-toplevel (the
# evaluation), nix-core (the core's evaluation), nix-build-core (the core
# built into the new disk), nix-age, nix-disko, nix-git.
fake_nix() {
    local expr='' kind arg
    local -a args=("$@")
    case "$1 $*" in
        run*'#disko'*) kind=disko ;;
        run*'nixpkgs#git'*) kind=git ;;
        build*'nixpkgs#age'*) kind=age ;;
        eval*nixosConfigurations*) kind=toplevel ;;
        eval*coreSystems*) kind=core ;;
        build*coreSystems*) kind=build-core ;;
        eval*') // builtins.fromJSON (builtins.readFile '*) kind=merge ;;
        eval*fetchTree*) kind=fetch ;;
        eval*'#lib.configLock') kind=lock ;;
        eval*builtins.attrNames*) kind=inputs ;;
        eval*'; v = import '*) kind=host ;;
        *) echo "fake nix: no answer for: $*" >&2 && return 1 ;;
    esac
    count_call "nix-$kind"
    # shellcheck source=/dev/null
    if [[ -f $T/hook/nix-$kind ]]; then source "$T/hook/nix-$kind"; fi
    if ! planned_status "nix-$kind"; then
        if [[ -f $T/out/nix-$kind.failed ]]; then cat "$T/out/nix-$kind.failed"; fi
        return 1
    fi
    while (($#)); do
        arg=$1
        shift
        if [[ $arg == --expr ]]; then expr=$1; fi
    done
    case $kind in
        host)
            # "let os = OS; root = ROOT; host = HOST; ...; v = import ...; in EXPR"
            nix_host_eval "$(sed -E 's/^let os = ([^;]*); .*$/\1/' <<<"$expr")" "$(sed -E 's/^.*; root = ([^;]*); .*$/\1/' <<<"$expr")" \
                "$(sed -E 's/^.*; host = ([^;]*); .*$/\1/' <<<"$expr")" "${expr#*\"/variables.nix\"); in }"
            ;;
        merge)
            # "builtins.fromJSON (builtins.readFile A) // builtins.fromJSON (builtins.readFile B)"
            expr=${expr#'builtins.fromJSON (builtins.readFile '}
            jq -cSs '.[0] + .[1]' "${expr%%) // *}" "$(sed -E 's/^.*readFile ([^)]*)\)$/\1/' <<<"$expr")"
            ;;
        inputs) printf '%s' "${NIX_INPUTS-nixpkgs home-manager}" ;;
        # The lock that pins the OS: of a commit, unless the test says the
        # OS has changes nobody committed ($T/out/nix-lock).
        lock) if [[ -f $T/out/nix-lock ]]; then cat "$T/out/nix-lock"; else printf '{"nodes":{"succubi-os":{"locked":{"type":"github","rev":"%040d"}}}}' 7; fi ;;
        fetch) printf /nix/store/fetched ;;
        toplevel) printf /nix/store/system.drv ;;
        core) printf /nix/store/core.drv ;;
        build-core)
            # As `nix build --print-out-paths` into the new disk: what it
            # copies and builds on stderr, the system's path on stdout.
            printf "copying path '/nix/store/one' from 'auto'...\nbuilding '/nix/store/two.drv'...\n" >&2
            echo /nix/store/core-system
            ;;
        age)
            # A store path with age-keygen in it, as `nix build` prints.
            mkdir -p "$ROOTFS/nix/store/age/bin"
            ln -sf "$(PATH=$REAL_PATH command -v age-keygen)" "$ROOTFS/nix/store/age/bin/age-keygen"
            echo "/nix/store/age"
            ;;
        disko)
            # shellcheck disable=SC2153 # TARGET is the tests' (system.bash), not this function's target
            mkdir -p "$TARGET/etc" "$TARGET/boot" "$TARGET/home"
            echo "$TARGET|/dev/mapper/root|btrfs|rw|rw" >>"$T/mounts"
            echo "$TARGET/boot|${BOOT_PARTITION-/dev/vda1}|${BOOT_FSTYPE-vfat}|rw,fmask=0077|rw" >>"$T/mounts"
            ;;
        git)
            while [[ ${args[0]} != -- ]]; do args=("${args[@]:1}"); done
            PATH=$REAL_PATH git "${args[@]:1}"
            ;;
    esac
}

# --- The commands that change the machine ---------------------------------

# install without -o/-g: there's no root here to hand files to.
fake_install() {
    local -a args=()
    while (($#)); do
        case $1 in
            -o | -g) shift ;;
            *) args+=("$1") ;;
        esac
        shift
    done
    PATH=$REAL_PATH install "${args[@]}"
}

fake_ssh_keygen() {
    local file=${*: -1}
    echo PRIVATE >"$file"
    echo "ssh-ed25519 AAAAFAKEKEY root@machine" >"$file.pub"
}

fake_chpasswd() { cat >"$T/chpasswd"; }

# mkpasswd -m yescrypt -s: a "hash" that shows what was typed.
fake_mkpasswd() { printf 'hash-of-%s\n' "$(cat)"; }

# nixos-install: its users, as the real one leaves them in /etc/passwd.
fake_nixos_install() {
    planned_output nixos-install
    mkdir -p "$TARGET/etc" "$TARGET/home/${INSTALLED_USER-tester}"
    if [[ ! -f $TARGET/etc/passwd ]]; then
        printf 'root:x:0:0::/root:/bin/sh\n%s:x:%s:%s::/home/%s:/bin/sh\n' "${INSTALLED_USER-tester}" \
            "$(id -u)" "$(id -g)" "${INSTALLED_USER-tester}" >"$TARGET/etc/passwd"
    fi
}

# script -qefc COMMAND LOG: the command's output on screen and in LOG, as
# the real one, but without a terminal of its own: the real one reads
# everything typed ahead (the tests' answers) to pass it on.
fake_script() {
    bash -c "$2" </dev/null 2>&1 | tee "$3"
    return "${PIPESTATUS[0]}"
}

fake_nproc() { echo "${NPROC-8}"; }
fake_tty() { echo "${TTY_NAME-/dev/pts/0}"; }
