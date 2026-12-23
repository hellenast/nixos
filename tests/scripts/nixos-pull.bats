#!/usr/bin/env bats
# `nixos-pull` (modules/system/nix.nix): git pull that copes with a
# rewritten history on GitHub and never throws anything away.

load helpers

setup() {
    common_setup
    origin_and_clone
    other_clone
    repo=$HOME/nixos
    pull=$(testable "$TOOL_PULL")
}

head_of() { git -C "$1" rev-parse HEAD; }
subjects() { git -C "$repo" log --format=%s | paste -sd, -; }

@test "nixos-pull: already up to date" {
    run "$pull"
    [ "$status" -eq 0 ]
    [[ $output == *"Already up to date."* ]]
}

@test "nixos-pull: behind GitHub: fast-forwards" {
    commit "$T/other" second
    git -C "$T/other" push --quiet 2>/dev/null
    run "$pull"
    [ "$status" -eq 0 ]
    [[ $output == *"Updated to"* ]]
    [ "$(head_of "$repo")" = "$(head_of "$T/other")" ]
}

@test "nixos-pull: ahead only: nothing to pull" {
    commit "$repo" local-one
    before=$(head_of "$repo")
    run "$pull"
    [ "$status" -eq 0 ]
    [[ $output == *"Nothing to pull: 1 local commit(s) not pushed yet."* ]]
    [ "$(head_of "$repo")" = "$before" ]
}

@test "nixos-pull: takes the folder as an argument" {
    commit "$T/other" second
    git -C "$T/other" push --quiet 2>/dev/null
    mv "$repo" "$T/moved"
    run "$pull" "$T/moved"
    [ "$status" -eq 0 ]
    [ "$(head_of "$T/moved")" = "$(head_of "$T/other")" ]
}

@test "nixos-pull: a branch with no upstream" {
    git -C "$repo" checkout --quiet -b lonely
    run "$pull"
    [ "$status" -eq 1 ]
    [[ $output == *"has no upstream to pull from"* ]]
}

@test "nixos-pull: a commit reworded on GitHub replaces the old copy" {
    commit "$T/other" second
    git -C "$T/other" push --quiet 2>/dev/null
    run "$pull"
    git -C "$T/other" commit --quiet --amend -m "second, reworded"
    git -C "$T/other" push --quiet --force 2>/dev/null
    run "$pull"
    [ "$status" -eq 0 ]
    [[ $output == *"with no local commits left over"* ]]
    [ "$(head_of "$repo")" = "$(head_of "$T/other")" ]
    [ "$(subjects)" = "second, reworded,first" ]
}

@test "nixos-pull: commits made on two machines: the local one is kept on top" {
    commit "$T/other" from-elsewhere
    git -C "$T/other" push --quiet 2>/dev/null
    commit "$repo" local-one other-file
    run "$pull"
    [ "$status" -eq 0 ]
    [[ $output == *"1 local commit(s) kept on top"* ]]
    [ "$(subjects)" = "local-one,from-elsewhere,first" ]
}

@test "nixos-pull: uncommitted changes survive a rebase" {
    commit "$T/other" from-elsewhere
    git -C "$T/other" push --quiet 2>/dev/null
    commit "$repo" local-one other-file
    echo "work in progress" >>"$repo/other-file"
    run "$pull"
    [ "$status" -eq 0 ]
    [ "$(tail -n 1 "$repo/other-file")" = "work in progress" ]
    [ "$(subjects)" = "local-one,from-elsewhere,first" ]
}

# A machine's own user.json, as succubi-settings and fresh-install.sh
# leave it: there, and known to git only as "to be added".
to_be_added() {
    mkdir -p "$repo/hosts/here"
    echo '{ "timeZone": "Asia/Tokyo" }' >"$repo/hosts/here/user.json"
    echo 'with a space' >"$repo/a file"
    git -C "$repo" add -N hosts/here/user.json "a file"
}

@test "nixos-pull: files git only knows as to be added survive a rebase, still to be added" {
    commit "$T/other" from-elsewhere
    git -C "$T/other" push --quiet 2>/dev/null
    commit "$repo" local-one other-file
    echo "work in progress" >>"$repo/other-file"
    to_be_added
    run "$pull"
    [ "$status" -eq 0 ]
    [[ $output == *"1 local commit(s) kept on top"* ]]
    [ "$(subjects)" = "local-one,from-elsewhere,first" ]
    [ "$(cat "$repo/hosts/here/user.json")" = '{ "timeZone": "Asia/Tokyo" }' ]
    [ "$(git -C "$repo" status --porcelain)" = ' A "a file"
 A hosts/here/user.json
 M other-file' ]
}

@test "nixos-pull: a history rewritten on GitHub, with nothing here but a file to be added" {
    commit "$T/other" second
    git -C "$T/other" push --quiet 2>/dev/null
    run "$pull"
    git -C "$T/other" commit --quiet --amend -m "second, reworded"
    git -C "$T/other" push --quiet --force 2>/dev/null
    to_be_added
    run "$pull"
    [ "$status" -eq 0 ]
    [ "$(head_of "$repo")" = "$(head_of "$T/other")" ]
    [ "$(git -C "$repo" status --porcelain)" = ' A "a file"
 A hosts/here/user.json' ]
}

@test "nixos-pull: a conflict leaves the files to be added as they were" {
    commit "$T/other" theirs
    git -C "$T/other" push --quiet 2>/dev/null
    commit "$repo" ours
    to_be_added
    before=$(head_of "$repo")
    run "$pull"
    [ "$status" -eq 1 ]
    [[ $output == *"nothing was changed"* ]]
    [ "$(head_of "$repo")" = "$before" ]
    [ "$(git -C "$repo" status --porcelain)" = ' A "a file"
 A hosts/here/user.json' ]
}

@test "nixos-pull: a conflict changes nothing" {
    commit "$T/other" theirs
    git -C "$T/other" push --quiet 2>/dev/null
    commit "$repo" ours
    before=$(head_of "$repo")
    run "$pull"
    [ "$status" -eq 1 ]
    [[ $output == *"nothing was changed"* ]]
    [ "$(head_of "$repo")" = "$before" ]
    [ -z "$(git -C "$repo" status --porcelain)" ]
    [ ! -d "$repo/.git/rebase-merge" ] && [ ! -d "$repo/.git/rebase-apply" ]
}
