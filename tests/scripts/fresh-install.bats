#!/usr/bin/env bats
# fresh-install.sh's functions, one at a time (the script only runs its
# main when it isn't sourced).

load helpers

setup() {
    common_setup
    d=$T/copy
    mkdir -p "$d"
}

# inst CODE [ARGS]: runs CODE with fresh-install.sh's functions loaded.
inst() {
    local code=$1
    shift
    run bash -c "source \"\$FRESH_INSTALL\"; WORK=\$T; $code" _ "$@"
}

# The files age_key_files names under $d, relative, one per line.
keys_found() {
    inst 'age_key_files "$1" | tr "\0" "\n" | sed "s|^$1/||" | sort' "$d"
}

# --- age_key_files ---------------------------------------------------

@test "age_key_files: a key file" {
    printf '# created: today\n%s\n' "$(fake_key)" >"$d/key.txt"
    echo hello >"$d/other.txt"
    keys_found
    [ "$output" = key.txt ]
}

@test "age_key_files: a key in the middle of a line (.envrc export)" {
    echo "export SOPS_AGE_KEY=$(fake_key)" >"$d/.envrc"
    keys_found
    [ "$output" = .envrc ]
}

@test "age_key_files: a post-quantum key" {
    fake_pq_key >"$d/pq.txt"
    keys_found
    [ "$output" = pq.txt ]
}

@test "age_key_files: a key saved as UTF-16 (little endian, big endian, with BOM)" {
    fake_key | iconv -t UTF-16LE >"$d/le"
    fake_key | iconv -t UTF-16BE >"$d/be"
    fake_key | iconv -t UTF-16 >"$d/bom"
    keys_found
    [ "$output" = $'be\nbom\nle' ]
}

@test "age_key_files: the scripts that only mention the prefix aren't key files" {
    cp "$FRESH_INSTALL" "$d/fresh-install.sh"
    echo "grep '^AGE-SECRET-KEY-1' file" >"$d/notes"
    keys_found
    [ -z "$output" ]
}

@test "age_key_files: the boot test's public key is left alone" {
    mkdir -p "$d/tests/secrets" "$d/sub/tests/secrets"
    fake_key >"$d/tests/secrets/test-age-key.txt"
    fake_key >"$d/sub/tests/secrets/test-age-key.txt"
    keys_found
    [ "$output" = sub/tests/secrets/test-age-key.txt ]
}

@test "age_key_files: a file of exactly 1 MiB is read, a bigger one isn't" {
    { head -c $((1048576 - 75)) /dev/zero | tr '\0' x; printf '\n%s' "$(fake_key)"; } >"$d/exact"
    { head -c 1048576 /dev/zero | tr '\0' x; printf '\n%s' "$(fake_key)"; } >"$d/bigger"
    [ "$(stat -c %s "$d/exact")" -eq 1048576 ]
    keys_found
    [ "$output" = exact ]
}

@test "age_key_files: the folder's own .git is skipped, one further in isn't" {
    mkdir -p "$d/.git" "$d/vendor/.git"
    fake_key >"$d/.git/key"
    fake_key >"$d/vendor/.git/key"
    keys_found
    [ "$output" = vendor/.git/key ]
}

@test "age_key_files: a folder name with pattern characters" {
    d="$T/co[1]py*"
    mkdir -p "$d/tests/secrets"
    fake_key >"$d/tests/secrets/test-age-key.txt"
    fake_key >"$d/key.txt"
    run bash -c 'source "$FRESH_INSTALL"; age_key_files "$1" | tr "\0" "\n"' _ "$d"
    [ "$output" = "$d/key.txt" ]
}

@test "age_key_files: nothing found is not an error" {
    echo hello >"$d/a"
    inst 'age_key_files "$1"; echo "rc=$?"' "$d"
    [ "$output" = "rc=0" ]
}

# --- strip_age_keys --------------------------------------------------

@test "strip_age_keys: removes the key files, says which, keeps the rest" {
    fake_key >"$d/key.txt"
    echo "export K=$(fake_key)" >"$d/.envrc"
    echo keep >"$d/flake.nix"
    inst 'strip_age_keys "$1"' "$d"
    [ "$status" -eq 0 ]
    [[ $output == *"Left key.txt out of the copy"* ]]
    [[ $output == *"Left .envrc out of the copy"* ]]
    [ ! -e "$d/key.txt" ] && [ ! -e "$d/.envrc" ]
    [ -e "$d/flake.nix" ]
}

@test "strip_age_keys: stops when grep has no -P, instead of finding nothing" {
    fake_key >"$d/key.txt"
    stub grep 'for a in "$@"; do case "$a" in -*P*) echo "grep: no -P here" >&2; exit 2;; esac; done; exit 1'
    PATH="$STUBS:$PATH" inst 'strip_age_keys "$1"' "$d"
    [ "$status" -eq 1 ]
    [[ $output == *"grep has no -P"* ]]
    [ -e "$d/key.txt" ]
}

# --- key_text, try_age_key, search_dir -------------------------------

@test "try_age_key: keeps the key secrets.yaml is encrypted for" {
    age-keygen -o "$T/key.txt" 2>/dev/null
    age-keygen -o "$T/wrong.txt" 2>/dev/null
    inst 'AGE_KEYGEN=age-keygen; RECIPIENTS=$(age-keygen -y "$1")
          try_age_key "$2" stick && exit 9
          try_age_key "$1" stick; echo "rc=$? from=$AGE_KEY_FROM"; cat "$AGE_KEY"' "$T/key.txt" "$T/wrong.txt"
    [[ $output == *"rc=0 from=stick"* ]]
    [[ $output == *"$(grep '^AGE-SECRET-KEY-1' "$T/key.txt")"* ]]
}

@test "try_age_key: a key saved as UTF-16, with Windows line ends" {
    age-keygen -o "$T/key.txt" 2>/dev/null
    sed 's/$/\r/' "$T/key.txt" | iconv -t UTF-16 >"$T/win.txt"
    inst 'AGE_KEYGEN=age-keygen; RECIPIENTS=$(age-keygen -y "$1"); try_age_key "$2" stick; echo "rc=$?"' "$T/key.txt" "$T/win.txt"
    [[ $output == *"rc=0"* ]]
}

@test "try_age_key: a post-quantum key, and its recipient read whole from secrets.yaml" {
    age-keygen -pq -o "$T/pq.txt" 2>/dev/null
    printf 'sops:\n  age:\n    - recipient: %s\n    - recipient: age1%s\n' \
        "$(age-keygen -y "$T/pq.txt")" "$(printf 'q%.0s' {1..58})" >"$T/secrets.yaml"
    # The pattern find_age_key reads the recipients with.
    pattern=$(grep -o "grep -oE '[^']*' \"\$CONFIG_DIR/secrets/secrets.yaml\"" "$FRESH_INSTALL" | sed "s/grep -oE '\([^']*\)'.*/\1/")
    [ -n "$pattern" ]
    inst 'AGE_KEYGEN=age-keygen; RECIPIENTS=$(grep -oE "$3" "$2" | sort -u)
          echo "recipients=$(wc -l <<<"$RECIPIENTS")"; try_age_key "$1" stick; echo "rc=$?"' "$T/pq.txt" "$T/secrets.yaml" "$pattern"
    [[ $output == *"recipients=2"* ]]
    [[ $output == *"rc=0"* ]]
}

@test "search_dir: finds key files (plain, UTF-16, post-quantum) and repo copies" {
    mkdir -p "$d/succubi-os/modules" "$d/succubi-os/hosts" "$d/keys"
    touch "$d/succubi-os/flake.nix" "$d/succubi-os/variables.nix" "$d/succubi-os/modules/default.nix"
    fake_key >"$d/keys/key.txt"
    fake_key | iconv -t UTF-16 >"$d/keys/win-key.txt"
    fake_pq_key >"$d/keys/pq-key.txt"
    echo "not a key" >"$d/keys/notes.txt"
    inst 'search_dir "$1" stick
          for e in "${KEY_FILES[@]}"; do echo "key ${e%%"$SEP"*}"; done | sort
          for e in "${CANDIDATES[@]}"; do echo "repo ${e%%"$SEP"*}"; done' "$d"
    [ "$status" -eq 0 ]
    [ "$output" = "key $d/keys/key.txt
key $d/keys/pq-key.txt
key $d/keys/win-key.txt
repo $d/succubi-os" ]
}

# --- fix_modes -------------------------------------------------------

# A copy off a FAT stick: everything executable.
fat_copy() {
    git init --quiet "$d"
    echo a >"$d/plain.nix"
    echo b >"$d/tool"
    echo c >"$d/run.sh"
    chmod 755 "$d/tool"
    git -C "$d" add .
    git -C "$d" commit --quiet -m first
    chmod -R a+x "$d/plain.nix" "$d/tool" "$d/run.sh"
}

mode() { stat -c %a "$1"; }

@test "fix_modes: restores the modes git recorded" {
    fat_copy
    inst 'fix_modes "$1"' "$d"
    [ "$status" -eq 0 ]
    [ "$(mode "$d/plain.nix")" = 644 ]
    [ "$(mode "$d/tool")" = 755 ]
    [ "$(mode "$d/run.sh")" = 644 ]
    [ -z "$(git -C "$d" status --porcelain)" ]
}

@test "fix_modes: a file git lists that isn't in the copy doesn't stop the install" {
    fat_copy
    rm "$d/tool"
    inst 'fix_modes "$1"; echo done' "$d"
    [ "$status" -eq 0 ]
    [[ $output == *done ]]
}

@test "fix_modes: without .git, scripts are executable and the rest isn't" {
    echo a >"$d/plain.nix"
    echo c >"$d/run.sh"
    chmod 777 "$d/plain.nix" "$d/run.sh"
    inst 'fix_modes "$1"' "$d"
    [ "$(mode "$d/plain.nix")" = 644 ]
    [ "$(mode "$d/run.sh")" = 755 ]
}

@test "fix_modes: an index that lists nothing falls back to the *.sh rule, without a warning" {
    git init --quiet "$d"
    echo c >"$d/run.sh"
    inst 'fix_modes "$1"' "$d"
    [ "$(mode "$d/run.sh")" = 755 ]
    [[ $output != *"Couldn't ask git"* ]]
}

@test "fix_modes: git failing is said, and falls back to the *.sh rule" {
    fat_copy
    stub git 'exit 1'
    PATH="$STUBS:$PATH" inst 'fix_modes "$1"' "$d"
    [ "$status" -eq 0 ]
    [[ $output == *"Couldn't ask git"* ]]
    [ "$(mode "$d/run.sh")" = 755 ]
    [ "$(mode "$d/tool")" = 644 ]
}

# --- drop_foreign_git ------------------------------------------------

@test "drop_foreign_git: a real .git folder stays" {
    git init --quiet "$d"
    inst 'drop_foreign_git "$1" "$1"; echo "no_history=${NO_HISTORY-}"' "$d"
    [ -d "$d/.git" ]
    [ "$output" = "no_history=" ]
}

@test "drop_foreign_git: a worktree's pointer goes, and the copy has no history" {
    git init --quiet "$T/main"
    commit "$T/main" first
    git -C "$T/main" worktree add --quiet "$T/source" -b side
    cp -a "$T/source/." "$d/"
    inst 'drop_foreign_git "$1" "$2"; echo "no_history=${NO_HISTORY-}"' "$d" "$T/source"
    [ ! -e "$d/.git" ]
    [[ $output == *"installed without git history"* ]]
    [[ $output == *"no_history=1" ]]
    # The repo it pointed at was not written to.
    [ -z "$(git -C "$T/main" status --porcelain)" ]
}

@test "drop_foreign_git: a .git symlink goes" {
    git init --quiet "$T/elsewhere"
    ln -s "$T/elsewhere/.git" "$d/.git"
    inst 'drop_foreign_git "$1" "$1"' "$d"
    [ ! -e "$d/.git" ] && [ ! -L "$d/.git" ]
    [ -d "$T/elsewhere/.git" ]
}

@test "drop_foreign_git: a git dir kept inside the folder comes along and works in the copy" {
    mkdir "$T/source"
    git init --quiet --separate-git-dir="$T/source/.gd" "$T/source"
    commit "$T/source" first
    [[ $(cat "$T/source/.git") == "gitdir: /"* ]]
    cp -a "$T/source/." "$d/"
    inst 'drop_foreign_git "$1" "$2"; echo "no_history=${NO_HISTORY-}"' "$d" "$T/source"
    [ "$(cat "$d/.git")" = "gitdir: .gd" ]
    [[ $output == *"no_history=" ]]
    # Moved somewhere else, as ~/succubi-os will be, it's still a repo.
    mv "$d" "$T/moved"
    [ "$(git -C "$T/moved" log --format=%s)" = first ]
}

# --- set_host_line, new_host, list_hosts -----------------------------

# A machine's variables.nix in a made-up repo.
host_fixture() {
    mkdir -p "$d/hosts/one" "$d/hosts/one-b" "$d/hosts/two"
    touch "$d/hosts/one-b/variables.nix" "$d/hosts/two/variables.nix"
    cat >"$d/hosts/one/variables.nix" <<'NIX'
# one: the first machine.
# Its second line of description.
#
# Every machine sets these.
{
  isLaptop = false;
  # "amd" or "intel".
  cpu = "amd";
  gpus = [ "amd" ];  
  gpuBusIds = { };
  monitors = [
    { output = "DP-1"; }
  ];
}
NIX
}

@test "set_host_line: rewrites the one line, and nothing else" {
    host_fixture
    cp "$d/hosts/one/variables.nix" "$T/before"
    inst 'CONFIG_DIR=$1 HOST=one; set_host_line cpu "\"intel\""; set_host_line isLaptop true
          set_host_line gpus "[ \"intel\" \"nvidia\" ]"; set_host_line gpuBusIds "{ intel = \"PCI:0:2:0\"; nvidia = \"PCI:1:0:0\"; }"' "$d"
    [ "$status" -eq 0 ]
    run diff "$T/before" "$d/hosts/one/variables.nix"
    [ "$(grep -c '^[<>]' <<<"$output")" -eq 8 ]
    grep -qx '  isLaptop = true;' "$d/hosts/one/variables.nix"
    grep -qx '  cpu = "intel";' "$d/hosts/one/variables.nix"
    # The spaces after the line's ; stay.
    grep -qx '  gpus = \[ "intel" "nvidia" \];  ' "$d/hosts/one/variables.nix"
    grep -qx '  gpuBusIds = { intel = "PCI:0:2:0"; nvidia = "PCI:1:0:0"; };' "$d/hosts/one/variables.nix"
}

@test "set_host_line: a value with &, | and \\ goes in as written" {
    host_fixture
    inst 'CONFIG_DIR=$1 HOST=one; set_host_line cpu "$2"' "$d" '"a&b\c|d"'
    [ "$status" -eq 0 ]
    grep -qxF '  cpu = "a&b\c|d";' "$d/hosts/one/variables.nix"
}

@test "set_host_line: no such line, a line spread over several, or two of them, stops it" {
    host_fixture
    cp "$d/hosts/one/variables.nix" "$T/before"
    inst 'CONFIG_DIR=$1 HOST=one; set_host_line vendor "\"asus\""' "$d"
    [ "$status" -ne 0 ]
    [[ $output == *"has 0 one-line 'vendor = ...;' entries instead of one"* ]]
    inst 'CONFIG_DIR=$1 HOST=one; set_host_line monitors "[ ]"' "$d"
    [ "$status" -ne 0 ]
    printf '  cpu = "intel";\n' >>"$d/hosts/one/variables.nix"
    cp "$d/hosts/one/variables.nix" "$T/before"
    inst 'CONFIG_DIR=$1 HOST=one; set_host_line cpu "\"amd\""' "$d"
    [ "$status" -ne 0 ]
    [[ $output == *"has 2 one-line"* ]]
    cmp "$T/before" "$d/hosts/one/variables.nix"
}

@test "new_host: a copy of the template, with the opening description replaced" {
    host_fixture
    inst 'CONFIG_DIR=$1; new_host three one >/dev/null; cat "$1/hosts/three/variables.nix"' "$d"
    [ "$status" -eq 0 ]
    [ "$(sed -n 1p <<<"$output")" = "# three: set up by fresh-install.sh, from one's settings." ]
    [ "$(sed -n 2p <<<"$output")" = "#" ]
    [[ $output != *"the first machine"* && $output != *"second line"* ]]
    diff <(tail -n +3 <<<"$output") <(tail -n +4 "$d/hosts/one/variables.nix")
}

@test "new_host: a template without that opening is copied as it is" {
    host_fixture
    sed -i '1,2d' "$d/hosts/one/variables.nix"
    inst 'CONFIG_DIR=$1; new_host three one >/dev/null; cmp "$1/hosts/three/variables.nix" "$1/hosts/one/variables.nix"' "$d"
    [ "$status" -eq 0 ]
}

@test "new_host: what only the repo's own machines leave out isn't copied" {
    host_fixture
    cat >>"$d/hosts/one/variables.nix" <<'EOF'
  disabledModules = [
    "gaming/vr.nix"  # stays left out
    "desktop/flatpak-store.nix"         # for other people's machines
  ];
EOF
    inst 'CONFIG_DIR=$1; new_host three one >/dev/null; cat "$1/hosts/three/variables.nix"' "$d"
    [ "$status" -eq 0 ]
    [[ $output == *'"gaming/vr.nix"  # stays left out'* ]]
    [[ $output != *flatpak-store* ]]
}

@test "new_host: a copy of one of the repo's machines gets Bazaar back, and nothing else" {
    cp -r --no-preserve=mode "$REPO" "$T/config"
    inst 'CONFIG_DIR=$1; new_host friend hyena-lt-intel >/dev/null' "$T/config"
    [ "$status" -eq 0 ]
    list() { sed -n '/disabledModules = \[/,/\];/p' "$1"; }
    grep -q flatpak-store "$T/config/hosts/hyena-lt-intel/variables.nix"
    ! grep -q flatpak-store "$T/config/hosts/friend/variables.nix"
    diff <(list "$T/config/hosts/hyena-lt-intel/variables.nix" | grep -v flatpak-store) \
         <(list "$T/config/hosts/friend/variables.nix")
}

@test "list_hosts: sorted so a name comes before the longer ones starting with it" {
    host_fixture
    mkdir "$d/hosts/not-a-machine"
    inst 'CONFIG_DIR=$1; list_hosts; echo --; list_hosts "$1"' "$d"
    [ "$output" = $'one\none-b\ntwo\n--\none\none-b\ntwo' ]
}

# --- parse_args ------------------------------------------------------

@test "parse_args: the options, and a source made absolute" {
    mkdir -p "$d/src"
    : >"$T/key.txt"
    inst 'cd "$1"; parse_args --dry-run --host one --disk /dev/sdz --age-key ../key.txt --build-elsewhere src
          echo "$DRY_RUN $RESUME $ELSEWHERE $HOST_ARG $DISK_ARG $AGE_KEY_ARG $SOURCE_ARG $PWD"' "$d"
    [ "$status" -eq 0 ]
    [ "$output" = "1 0 1 one /dev/sdz $T/key.txt $d/src /" ]
}

@test "parse_args: --no-ssh" {
    inst 'parse_args --no-ssh; echo "$NO_SSH"'
    [ "$output" = 1 ]
}

@test "parse_args: a git URL as the source is left alone" {
    inst 'parse_args https://example.org/repo.git; echo "$SOURCE_ARG"'
    [ "$output" = https://example.org/repo.git ]
}

@test "parse_args: what it refuses" {
    inst 'parse_args --host'
    [ "$status" -ne 0 ]
    [[ $output == *"--host needs a machine name"* ]]
    inst 'parse_args --disk'
    [ "$status" -ne 0 ]
    inst 'parse_args --age-key "$1/none.txt"' "$T"
    [ "$status" -ne 0 ]
    [[ $output == *"--age-key needs a readable file"* ]]
    inst 'parse_args --wipe-everything'
    [ "$status" -ne 0 ]
    [[ $output == *"Unknown option --wipe-everything"* ]]
    inst 'parse_args one two'
    [ "$status" -ne 0 ]
    [[ $output == *"Only one SOURCE"* ]]
}

@test "parse_args: --help prints the usage and does nothing else" {
    inst 'parse_args --help; echo not reached'
    [ "$status" -eq 0 ]
    [[ $output == "Usage: sudo bash fresh-install.sh"* ]]
    [[ $output != *"not reached"* ]]
}

# --- Small helpers ---------------------------------------------------

@test "nix_code: comments, blank lines and spacing don't count as a difference" {
    printf '# Generated.\n{ config, ... }:\n\n{\n  boot.kernelModules = [ "kvm-amd" ];   # for VMs\n}\n' >"$T/a.nix"
    printf '{ config, ... }:\n{\n\tboot.kernelModules  =  [ "kvm-amd" ];\n}\n' >"$T/b.nix"
    printf '{ config, ... }:\n{\n  boot.kernelModules = [ "kvm-intel" ];\n}\n' >"$T/c.nix"
    inst 'diff <(nix_code "$1/a.nix") <(nix_code "$1/b.nix") && echo same
          diff <(nix_code "$1/a.nix") <(nix_code "$1/c.nix") >/dev/null || echo different
          : >"$1/empty.nix"; nix_code "$1/empty.nix"; echo "rc=$?"' "$T"
    [ "$output" = $'same\ndifferent\nrc=0' ]
}

@test "first_error: the first error of a build log, up to where the next one starts" {
    printf '%s\n' 'building...' 'error: builder for foo failed' '  last lines of its log' 'error: 1 dependencies failed' 'more' >"$T/build.log"
    inst 'first_error "$1"' "$T/build.log"
    [ "$output" = $'error: builder for foo failed\n  last lines of its log' ]
    { echo 'error: long'; seq 100; } >"$T/build.log"
    inst 'first_error "$1" | wc -l' "$T/build.log"
    [ "$output" -eq 45 ]
    echo 'all fine' >"$T/build.log"
    inst 'first_error "$1"; echo "rc=$?"' "$T/build.log"
    [ "$output" = "rc=0" ]
}

@test "duration: seconds, and minutes from 60 on" {
    inst 'duration 0; echo; duration 59; echo; duration 60; echo; duration 3725'
    [ "$output" = $'0s\n59s\n1m00s\n62m05s' ]
}

@test "parse_args: --resume" {
    inst 'parse_args --resume; echo "$RESUME"'
    [ "$output" = 1 ]
}

@test "drop_foreign_git: a relative pointer stays when it leads inside the folder, and goes when it doesn't" {
    mkdir -p "$d/.gd" "$T/elsewhere"
    echo 'gitdir: .gd' >"$d/.git"
    inst 'drop_foreign_git "$1" "$1"; echo "no_history=${NO_HISTORY-}"' "$d"
    [ "$(cat "$d/.git")" = 'gitdir: .gd' ]
    [[ $output == *"no_history=" ]]
    echo 'gitdir: ../elsewhere' >"$d/.git"
    inst 'drop_foreign_git "$1" "$1"; echo "no_history=${NO_HISTORY-}"' "$d"
    [ ! -e "$d/.git" ]
    [[ $output == *"no_history=1" ]]
}
