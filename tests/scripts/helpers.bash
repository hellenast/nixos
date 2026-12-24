# Shared by the .bats files here (tests/scripts.nix runs them).
#
# The scripts under test are the built ones, exactly as installed, with
# only their surroundings swapped: `testable` makes a copy whose PATH
# starts with a folder of stand-ins (nix, pkexec, notify-send, ...) and
# whose /run/current-system is a folder of the test's own. Each stand-in
# writes what it was asked into $LOG.

common_setup() {
    T=$BATS_TEST_TMPDIR
    export T HOME=$T/home LOG=$T/log STUBS=$T/stubs FAKE_RUN=$T/run XDG_STATE_HOME=$T/state
    export SYS=$FAKE_RUN/current-system/sw/bin
    mkdir -p "$HOME" "$LOG" "$STUBS" "$SYS" "$T/bin"
    export GIT_CONFIG_GLOBAL=$T/gitconfig GIT_CONFIG_NOSYSTEM=1
    export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.org
    export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.org
    # For the coverage report (tests/coverage.sh): every bash the test
    # starts writes down the commands it runs.
    if [[ -n ${COVERAGE_ENV-} ]]; then export BASH_ENV=$COVERAGE_ENV; fi
    # For the mutation tests (tests/mutate.py): each test's commands in a
    # file of its own, next to its name, so it's known which tests run
    # which lines.
    if [[ -n ${COVERAGE_TRACES-} ]]; then
        mkdir -p "$COVERAGE_TRACES/${BATS_TEST_FILENAME##*/}"
        export COVERAGE_TRACE=$COVERAGE_TRACES/${BATS_TEST_FILENAME##*/}/$BATS_SUITE_TEST_NUMBER.trace
        printf '%s\n' "$BATS_TEST_DESCRIPTION" >"${COVERAGE_TRACE%.trace}.name"
    fi
    git config --global init.defaultBranch main
    git config --global advice.detachedHead false
}

# stub NAME BODY [DIR]: an executable stand-in (in $STUBS unless DIR).
stub() {
    local file=${3:-$STUBS}/$1
    printf '#!%s\n%s\n' "$BASH" "$2" >"$file"
    chmod +x "$file"
}

# testable FILE: prints the path of FILE's copy for testing.
testable() {
    local copy
    copy=$T/bin/$(basename "$1")
    # For the coverage report (tests/coverage.sh) the copy goes to one
    # place instead, the same file from every test, so the lines they ran
    # add up.
    if [[ -n ${COVERAGE_SRC-} ]]; then copy=$COVERAGE_SRC/$(basename "$1"); fi
    sed -e "s|^export PATH=\"|export PATH=\"$STUBS:|" \
        -e "s|/run/current-system|$FAKE_RUN/current-system|g" \
        -e "s|/run/wrappers/bin/pkexec|$STUBS/pkexec|g" \
        -e "s|/nix/store/[a-z0-9]*-restart-shell-if-changed/bin/restart-shell-if-changed|$STUBS/restart-shell|g" \
        "$1" >"$copy"
    chmod +x "$copy"
    grep -q "^export PATH=\"$STUBS:" "$copy" || { echo "testable: $1 has no PATH line to extend" >&2; return 1; }
    printf '%s\n' "$copy"
}

# A made-up age key: the right shape, belonging to nobody.
fake_key() { printf 'AGE-SECRET-KEY-1%s' "$(printf 'Q%.0s' {1..58})"; }
fake_pq_key() { printf 'AGE-SECRET-KEY-PQ-1%s' "$(printf 'Q%.0s' {1..90})"; }

commit() { # commit REPO SUBJECT [FILE]: a commit that changes FILE.
    local file=${3:-file}
    echo "$2" >>"$1/$file"
    git -C "$1" add -- "$file"
    git -C "$1" commit --quiet -m "$2"
}

# origin_and_clone: a bare "GitHub" in $T/origin and ~/succubi-os cloned from it,
# with one commit.
origin_and_clone() {
    git init --quiet --bare "$T/origin"
    git clone --quiet "$T/origin" "$HOME/succubi-os" 2>/dev/null
    commit "$HOME/succubi-os" first
    git -C "$HOME/succubi-os" push --quiet -u origin main 2>/dev/null
}

# Another machine's checkout of the same origin, in $T/other.
other_clone() {
    git clone --quiet "$T/origin" "$T/other" 2>/dev/null
}

# config_repo: ~/.succubi-os as the installer makes it, a config repo: a
# git repo of its own with no remote, whose flake.lock pins SuccubiOS (the
# bare repo in $T/origin, which origin_and_clone makes) at the commit
# $T/origin has now.
config_repo() {
    config=$HOME/.succubi-os
    git init --quiet "$config"
    echo '{ }' >"$config/flake.nix"
    lock_os "$(git -C "$T/origin" rev-parse main)"
    git -C "$config" add -A
    git -C "$config" commit --quiet -m "this machine"
}

# lock_os REV: the config repo's flake.lock, pinning SuccubiOS at REV.
lock_os() {
    jq -n --arg url "$T/origin" --arg rev "$1" \
        '{nodes: {"succubi-os": {locked: {type: "git", url: $url, rev: $rev}}}, version: 7}' >"$HOME/.succubi-os/flake.lock"
}

# os_checkout TOOL DIR: TOOL's copy for testing, as on a machine whose
# variables name DIR as its checkout of the OS (osCheckout).
os_checkout() {
    sed -i "s|^\\( *\\)checkout=\"[^\"]*\"|\\1checkout=\"$2\"|" "$1"
    grep -q "checkout=\"$2\"" "$1"
}
