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
    mkdir -p "$d/nixos/modules" "$d/nixos/hosts" "$d/keys"
    touch "$d/nixos/flake.nix" "$d/nixos/variables.nix" "$d/nixos/modules/default.nix"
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
repo $d/nixos" ]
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
    # Moved somewhere else, as ~/nixos will be, it's still a repo.
    mv "$d" "$T/moved"
    [ "$(git -C "$T/moved" log --format=%s)" = first ]
}
