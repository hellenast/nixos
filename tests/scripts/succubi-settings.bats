#!/usr/bin/env bats
# `succubi-settings` (modules/system/settings.nix): who uses the machine,
# changed from a command instead of by editing user.json.
#
# ~/succubi-os is a made-up one: the shared user.json, and a folder for this
# machine in hosts/ (the command saves into hosts/<name>/user.json). What
# the running system was built with, which it compares against, is the
# file `deployed` writes; `deploy` is a stand-in that writes to
# $LOG/deploy. The time zones and languages are the real lists.

load helpers
bats_require_minimum_version 1.5.0

# Made for these tests; the second has no name after it.
KEY1='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOZv3u1FcPakdezBy2z08Cu3Sq8MEAlVFoc2my8soc4/ tester@laptop'
KEY2='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIM80exkodzMevCltjZxxwQl5EZ9zd9BZgeVp1tOVic9'

setup() {
    common_setup
    repo=$HOME/succubi-os
    host=$(cat /proc/sys/kernel/hostname)
    shared=$repo/user.json
    own=$repo/hosts/$host/user.json
    mkdir -p "$repo/hosts/$host"
    jq -n --arg key "$KEY1" '{
        username: "tester", userDescription: "Tester", timeZone: "Europe/Lisbon",
        defaultLocale: "en_US.UTF-8", sshAuthorizedKeys: [$key]
    }' >"$shared"
    cp "$shared" "$T/shared.before"
    stub deploy 'echo "deploy $*" >>"$LOG/deploy"'
    settings=$(testable "$TOOL_SETTINGS")
}

# deployed [FILTER]: the running system was built with the shared
# user.json, changed by the jq FILTER.
deployed() {
    mkdir -p "$FAKE_RUN/current-system/etc/succubios"
    jq "(. + { overridden: [] }) | ${1:-.}" "$shared" >"$FAKE_RUN/current-system/etc/succubios/user.json"
}

own() { jq -c "${1:-.}" "$own"; }
shared_untouched() { cmp -s "$shared" "$T/shared.before"; }

# --- show ---

@test "show: what's saved, the keys numbered and by their name" {
    run "$settings" show
    [ "$status" -eq 0 ]
    [ "$output" = "Name        Tester
Time zone   Europe/Lisbon
Language    en_US.UTF-8
SSH keys    1) tester@laptop
Username    tester" ]
}

@test "show: a key with no name by its start, a name with spaces whole" {
    jq --arg key "$KEY2" '.sshAuthorizedKeys = [$key, "ssh-ed25519 AAAAsame my old laptop"]' "$shared" >"$own"
    run "$settings" show
    [[ $output == *"SSH keys    1) ssh-ed25519 AAAAC3NzaC1lZDI1..., 2) my old laptop"* ]]
}

@test "show: no key says there's no SSH server" {
    echo '{ "sshAuthorizedKeys": [] }' >"$own"
    run "$settings" show
    [[ $output == *"SSH keys    none (no SSH server)"* ]]
}

@test "show: the machine's own values over the shared ones" {
    echo '{ "timeZone": "Asia/Tokyo" }' >"$own"
    run "$settings" show
    [[ $output == *"Name        Tester"* ]]
    [[ $output == *"Time zone   Asia/Tokyo"* ]]
}

@test "show: what the running system wasn't built with is listed as not deployed" {
    deployed
    echo '{ "timeZone": "Asia/Tokyo", "userDescription": "Someone" }' >"$own"
    run "$settings" show
    [ "${lines[-1]}" = 'Not deployed yet: Name, Time zone. Run `deploy` to apply.' ]
    # The line before it is empty.
    [[ $output == *"Username    tester"$'\n\n'"Not deployed yet"* ]]
}

@test "show: every setting can be the one not deployed" {
    deployed '.defaultLocale = "pt_BR.UTF-8" | .sshAuthorizedKeys = []'
    run "$settings" show
    [ "${lines[-1]}" = 'Not deployed yet: Language, SSH keys. Run `deploy` to apply.' ]
}

@test "show: nothing to deploy when the system was built with what's saved" {
    deployed
    run "$settings" show
    [[ $output != *"Not deployed"* ]]
    [ "${lines[-1]}" = "Username    tester" ]
}

@test "show: a system from before this command has nothing to compare with" {
    echo '{ "timeZone": "Asia/Tokyo" }' >"$own"
    run "$settings" show
    [ "$status" -eq 0 ]
    [[ $output != *"Not deployed"* ]]
}

@test "show: a setting the machine's variables.nix sets shows what the machine uses, and where" {
    deployed '.sshAuthorizedKeys = [] | .timeZone = "Asia/Tokyo" | .overridden = ["sshAuthorizedKeys", "timeZone"]'
    run "$settings" show
    [[ $output == *"Time zone   Asia/Tokyo  (set in hosts/$host/variables.nix)"* ]]
    [[ $output == *"SSH keys    none (no SSH server)  (set in hosts/$host/variables.nix)"* ]]
    [[ $output == *"Name        Tester"$'\n'* ]]
    # user.json says otherwise for both, and that's not something to deploy.
    [[ $output != *"Not deployed"* ]]
}

@test "show --json: the same, for the settings window" {
    deployed '.overridden = ["sshAuthorizedKeys"] | .sshAuthorizedKeys = []'
    echo '{ "timeZone": "Asia/Tokyo" }' >"$own"
    run "$settings" show --json
    [ "$status" -eq 0 ]
    [ "$(jq -r .host <<<"$output")" = "$host" ]
    [ "$(jq -r .saved.timeZone <<<"$output")" = Asia/Tokyo ]
    [ "$(jq -r .saved.username <<<"$output")" = tester ]
    [ "$(jq -r .applied.timeZone <<<"$output")" = Europe/Lisbon ]
    [ "$(jq -c '.applied | has("overridden")' <<<"$output")" = false ]
    [ "$(jq -c .overridden <<<"$output")" = '["sshAuthorizedKeys"]' ]
    [ "$(jq -c .pending <<<"$output")" = '["timeZone"]' ]
}

@test "show --json: before the first deploy with it: nothing applied, nothing pending" {
    echo '{ "timeZone": "Asia/Tokyo" }' >"$own"
    run "$settings" show --json
    [ "$(jq -c '[.applied, .overridden, .pending]' <<<"$output")" = '[null,[],[]]' ]
}

# --- Saving ---

@test "timezone: saved for this machine only, and nothing else in its file" {
    run "$settings" timezone America/Sao_Paulo
    [ "$status" -eq 0 ]
    [ "$output" = "Saved for this machine (~/succubi-os/hosts/$host/user.json). Run \`deploy\` to apply it." ]
    [ "$(own)" = '{"timeZone":"America/Sao_Paulo"}' ]
    [ "$(stat -c %a "$own")" = 644 ]
    shared_untouched
    # No temporary file left next to it.
    [ "$(ls -A "$repo/hosts/$host")" = user.json ]
}

@test "timezone: the machine's other settings stay" {
    echo '{ "userDescription": "Someone" }' >"$own"
    run "$settings" timezone America/Sao_Paulo
    [ "$(own)" = '{"userDescription":"Someone","timeZone":"America/Sao_Paulo"}' ]
}

@test "timezone: an older name for a zone is one too" {
    run "$settings" timezone Brazil/East
    [ "$status" -eq 0 ]
    [ "$(own .timeZone)" = '"Brazil/East"' ]
}

@test "timezone: already that: said, and nothing written" {
    run "$settings" timezone Europe/Lisbon
    [ "$status" -eq 0 ]
    [ "$output" = "The time zone is already Europe/Lisbon." ]
    [ ! -e "$own" ]
}

@test "timezone: not one: refused, with the ones close to it" {
    run "$settings" timezone Lisbon
    [ "$status" -eq 1 ]
    [ "${lines[0]}" = "Close to it: Europe/Lisbon" ]
    [ "${lines[1]}" = "succubi-settings: 'Lisbon' isn't a time zone (\`succubi-settings timezones\` lists them)." ]
    [ ! -e "$own" ]
}

@test "timezone: the city found with a space for its underscore, whatever the region" {
    run "$settings" timezone "Brasil/sao paulo"
    [ "$status" -eq 1 ]
    [ "${lines[0]}" = "Close to it: America/Sao_Paulo" ]
}

@test "timezone: at most 8 close ones, and none when nothing is" {
    run "$settings" timezone America
    [ "$status" -eq 1 ]
    [ "$(wc -w <<<"${lines[0]#Close to it: }")" -eq 8 ]
    run "$settings" timezone Nowhere/Atlantis
    [ "$status" -eq 1 ]
    [[ $output != *"Close to it"* ]]
    [ "${#lines[@]}" -eq 1 ]
}

@test "timezone: only a whole name counts" {
    run "$settings" timezone Europe/Lisbo
    [ "$status" -eq 1 ]
    run "$settings" timezone 'Europe/L.sbon'
    [ "$status" -eq 1 ]
}

@test "locale: the short form is completed" {
    run "$settings" locale pt_BR
    [ "$status" -eq 0 ]
    [ "$(own)" = '{"defaultLocale":"pt_BR.UTF-8"}' ]
}

@test "locale: the whole form, and already that" {
    run "$settings" locale pt_BR.UTF-8
    [ "$(own .defaultLocale)" = '"pt_BR.UTF-8"' ]
    run "$settings" locale pt_BR
    [ "$output" = "The language is already pt_BR.UTF-8." ]
}

@test "locale: not one: refused, with the ones close to it, as it was typed" {
    run "$settings" locale pt
    [ "$status" -eq 1 ]
    [ "${lines[0]}" = "Close to it: pt_BR.UTF-8 pt_PT.UTF-8" ]
    [ "${lines[1]}" = "succubi-settings: 'pt' isn't a language this system has (\`succubi-settings locales\` lists them)." ]
    run "$settings" locale pt_BR.ISO-8859-1
    [ "$status" -eq 1 ]
    [[ ${lines[0]} == "Close to it: pt_BR.UTF-8" ]]
    [ ! -e "$own" ]
}

@test "name: saved, spaces and accents included" {
    run "$settings" name "José da Conceição"
    [ "$status" -eq 0 ]
    [ "$(own)" = '{"userDescription":"José da Conceição"}' ]
    run "$settings" name "José da Conceição"
    [ "$output" = "The name is already José da Conceição." ]
}

@test "name: empty, too long, or with what /etc/passwd can't hold: refused" {
    run "$settings" name ""
    [ "$status" -eq 1 ]
    [ "$output" = "succubi-settings: the name can't be empty." ]
    run "$settings" name "$(printf 'x%.0s' {1..101})"
    [ "$status" -eq 1 ]
    [ "$output" = "succubi-settings: the name can't be longer than 100 characters." ]
    run "$settings" name "a:b"
    [ "$status" -eq 1 ]
    [ "$output" = "succubi-settings: the name can't have a colon or a line break in it." ]
    run "$settings" name "a"$'\n'"b"
    [ "$status" -eq 1 ]
    [ ! -e "$own" ]
}

@test "name: 100 characters is fine" {
    run "$settings" name "$(printf 'x%.0s' {1..100})"
    [ "$status" -eq 0 ]
    [ "$(own '.userDescription | length')" = 100 ]
}

@test "ssh-key add: after the ones already let in" {
    run "$settings" ssh-key add "$KEY2"
    [ "$status" -eq 0 ]
    [ "$(own)" = "$(jq -nc --arg a "$KEY1" --arg b "$KEY2" '{ sshAuthorizedKeys: [$a, $b] }')" ]
    shared_untouched
}

@test "ssh-key add: the first key of a machine that had none" {
    echo '{ "sshAuthorizedKeys": [] }' >"$own"
    run "$settings" ssh-key add "$KEY2"
    [ "$(own)" = "$(jq -nc --arg b "$KEY2" '{ sshAuthorizedKeys: [$b] }')" ]
}

@test "ssh-key add: the same key under another name is already there" {
    run "$settings" ssh-key add "${KEY1% *} another@name"
    [ "$status" -eq 0 ]
    [ "$output" = "That key is already let in." ]
    [ ! -e "$own" ]
    # And with no name at all.
    run "$settings" ssh-key add "${KEY1% *}"
    [ "$output" = "That key is already let in." ]
}

@test "ssh-key add: what isn't a public key is refused" {
    local bad
    for bad in "hello" "ssh-ed25519" "ssh-ed25519 AAAAnotakey name" "ssh-dsa ${KEY2#* }" \
        "$KEY2"$'\n'"$KEY1" "command=\"sh\" $KEY2" "ssh-ed25519 AAAA*C3 name" "x$KEY2"; do
        run "$settings" ssh-key add "$bad"
        [ "$status" -eq 1 ]
        [ "$output" = "succubi-settings: that isn't an SSH public key (one line, as in a .pub file: 'ssh-ed25519 AAAA... name')." ]
    done
    [ ! -e "$own" ]
}

@test "ssh-key remove: the one with that number" {
    jq --arg a "$KEY1" --arg b "$KEY2" -n '{ sshAuthorizedKeys: [$a, $b, "ssh-ed25519 AAAAthird c"] }' >"$own"
    run "$settings" ssh-key remove 2
    [ "$status" -eq 0 ]
    [ "$(own)" = "$(jq -nc --arg a "$KEY1" '{ sshAuthorizedKeys: [$a, "ssh-ed25519 AAAAthird c"] }')" ]
    run "$settings" ssh-key remove 2
    [ "$(own '.sshAuthorizedKeys | length')" = 1 ]
}

@test "ssh-key remove: the last one leaves an empty list, for this machine" {
    run "$settings" ssh-key remove 1
    [ "$status" -eq 0 ]
    [ "$(own)" = '{"sshAuthorizedKeys":[]}' ]
    shared_untouched
}

@test "ssh-key remove: a number no key has is refused" {
    local bad
    for bad in 0 2 -1 one 1x 01 ""; do
        run "$settings" ssh-key remove "$bad"
        [ "$status" -eq 1 ]
        [ "$output" = "succubi-settings: there's no key $bad: 1 key(s) are let in (\`succubi-settings show\` numbers them)." ]
    done
    [ ! -e "$own" ]
}

# --- --all ---

@test "--all: saved in the shared file, and the machine gets no file of its own" {
    run "$settings" --all timezone America/Sao_Paulo
    [ "$status" -eq 0 ]
    [ "$output" = 'Saved for every machine that has no value of its own (~/succubi-os/user.json). Run `deploy` to apply it.' ]
    [ "$(jq -r .timeZone "$shared")" = America/Sao_Paulo ]
    [ "$(jq -r .username "$shared")" = tester ]
    [ ! -e "$own" ]
}

@test "--all: it's the shared value that counts, not this machine's" {
    echo '{ "timeZone": "Asia/Tokyo" }' >"$own"
    run "$settings" --all timezone Europe/Lisbon
    [ "$output" = "The time zone is already Europe/Lisbon." ]
    run "$settings" --all timezone Asia/Tokyo
    [ "$(jq -r .timeZone "$shared")" = Asia/Tokyo ]

    jq --arg key "$KEY2" -n '{ sshAuthorizedKeys: [$key] }' >"$own"
    run "$settings" --all ssh-key add "$KEY2"
    [ "$(jq -c '.sshAuthorizedKeys | length' "$shared")" = 2 ]
    run "$settings" --all ssh-key remove 1
    [ "$(jq -c .sshAuthorizedKeys "$shared")" = "$(jq -nc --arg key "$KEY2" '[$key]')" ]
}

# --- What can't be changed ---

@test "a setting the machine's variables.nix sets is refused, except for the others with --all" {
    deployed '.overridden = ["sshAuthorizedKeys"]'
    run "$settings" ssh-key add "$KEY2"
    [ "$status" -eq 1 ]
    [ "$output" = "succubi-settings: on this machine, ~/succubi-os/hosts/$host/variables.nix sets sshAuthorizedKeys itself; change it there (or, for the other machines, with --all)." ]
    run "$settings" ssh-key remove 1
    [ "$status" -eq 1 ]
    [ ! -e "$own" ]
    run "$settings" --all ssh-key add "$KEY2"
    [ "$status" -eq 0 ]
    [ "$(jq '.sshAuthorizedKeys | length' "$shared")" = 2 ]
    # The settings it doesn't set are as free as ever.
    run "$settings" timezone Asia/Tokyo
    [ "$status" -eq 0 ]
}

@test "each setting is checked under its own name" {
    deployed '.overridden = ["userDescription", "timeZone", "defaultLocale"]'
    run "$settings" name Someone
    [[ $output == *"sets userDescription itself"* ]]
    run "$settings" timezone Asia/Tokyo
    [[ $output == *"sets timeZone itself"* ]]
    run "$settings" locale pt_BR
    [[ $output == *"sets defaultLocale itself"* ]]
    [ ! -e "$own" ]
    run "$settings" ssh-key add "$KEY2"
    [ "$status" -eq 0 ]
}

@test "username: never changed here" {
    run "$settings" username someone
    [ "$status" -eq 1 ]
    [[ $output == "succubi-settings: the username is chosen when installing:"* ]]
    shared_untouched
    [ ! -e "$own" ]
}

# --- The files ---

@test "a new file is made known to git, and nothing is committed" {
    git -C "$repo" init --quiet
    git -C "$repo" add user.json
    git -C "$repo" commit --quiet -m first
    run "$settings" timezone Asia/Tokyo
    [ "$status" -eq 0 ]
    [ "$(git -C "$repo" status --porcelain)" = " A hosts/$host/user.json" ]
    [ "$(git -C "$repo" rev-list --count HEAD)" = 1 ]
}

@test "a ~/succubi-os git can't be told about is no reason to stop" {
    mkdir "$repo/.git"
    run "$settings" timezone Asia/Tokyo
    [ "$status" -eq 0 ]
    [ "$(own .timeZone)" = '"Asia/Tokyo"' ]
    [[ $output == "Saved for this machine"* ]]
}

@test "a machine with no folder in hosts/ is told so" {
    rmdir "$repo/hosts/$host"
    run "$settings" timezone Asia/Tokyo
    [ "$status" -eq 1 ]
    [ "$output" = "succubi-settings: this machine ($host) has no folder in ~/succubi-os/hosts." ]
}

@test "a user.json that isn't JSON is said, and left as it is" {
    local file
    for file in "$own" "$shared"; do
        echo '{ "timeZone": "Asia/Tokyo" "userDescription": "x" }' >"$file"
        cp "$file" "$T/broken"
        run "$settings" show
        [ "$status" -eq 1 ]
        [[ $output == "succubi-settings: $file isn't JSON as user.json has it"* ]]
        run "$settings" --all timezone America/Sao_Paulo
        [ "$status" -eq 1 ]
        cmp -s "$file" "$T/broken"
        rm "$file"
        cp "$T/shared.before" "$shared"
    done
}

@test "a user.json that's JSON but not settings is refused the same" {
    echo '["Asia/Tokyo"]' >"$own"
    run "$settings" timezone America/Sao_Paulo
    [ "$status" -eq 1 ]
    [[ $output == *"isn't JSON as user.json has it"* ]]
    [ "$(cat "$own")" = '["Asia/Tokyo"]' ]
}

@test "no ~/succubi-os/user.json: said, whatever was asked" {
    rm "$shared"
    run "$settings" show
    [ "$status" -eq 1 ]
    [ "$output" = "succubi-settings: $shared not found." ]
    run "$settings" --all timezone Asia/Tokyo
    [ "$status" -eq 1 ]
}

# --- The command line ---

@test "timezones and locales: every value, one a line" {
    run "$settings" timezones
    [ "$status" -eq 0 ]
    [ "${#lines[@]}" -gt 400 ]
    grep -qx America/Sao_Paulo <<<"$output"
    grep -qx Brazil/East <<<"$output"
    [ "$output" = "$(sort -u <<<"$output")" ]
    run "$settings" locales
    [ "$status" -eq 0 ]
    [ "${#lines[@]}" -gt 200 ]
    grep -qx pt_BR.UTF-8 <<<"$output"
    # Nothing but language_COUNTRY.UTF-8: no C, no POSIX, no "translit_combining".
    ! grep -qvxE '[a-z]{2,3}_[A-Z]{2}\.UTF-8' <<<"$output"
}

@test "-h: how it's used" {
    run "$settings" -h
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "Usage: succubi-settings [--all] [COMMAND]" ]
    run "$settings" --help
    [ "$status" -eq 0 ]
    [[ $output == *"ssh-key remove N"* ]]
}

@test "an unknown command: how it's used, as an error" {
    run --separate-stderr "$settings" timezon Asia/Tokyo
    [ "$status" -eq 2 ]
    [ -z "$output" ]
    [[ $stderr == "Usage: succubi-settings"* ]]
}

@test "a setting takes exactly one value" {
    run "$settings" name Two Words
    [ "$status" -eq 1 ]
    [ "$output" = "succubi-settings: name takes one value (in quotes if it has spaces)." ]
    run "$settings" timezone
    [ "$status" -eq 1 ]
    [ "$output" = "succubi-settings: timezone takes one value (in quotes if it has spaces)." ]
    run "$settings" locale
    [ "$status" -eq 1 ]
    [ ! -e "$own" ]
}

@test "ssh-key: add or remove, with one value" {
    local wrong='succubi-settings: it'"'"'s `ssh-key add '"'"'KEY'"'"'` or `ssh-key remove N`.'
    run "$settings" ssh-key
    [ "$status" -eq 1 ]
    [ "$output" = "$wrong" ]
    run "$settings" ssh-key add
    [ "$output" = "$wrong" ]
    run "$settings" ssh-key add ssh-ed25519 AAAA name
    [ "$output" = "$wrong" ]
    run "$settings" ssh-key list 1
    [ "$output" = "$wrong" ]
    run "$settings" ssh-key remove
    [ "$status" -eq 1 ]
    [ ! -e "$own" ]
}

# --- The menu ---

# menu LINE...: the command with no arguments, and those lines typed.
menu() { run "$settings" < <(printf '%s\n' "$@"); }

@test "menu: what's saved, the choices, and q leaves" {
    menu q
    [ "$status" -eq 0 ]
    [ "$output" = "
Name        Tester
Time zone   Europe/Lisbon
Language    en_US.UTF-8
SSH keys    1) tester@laptop
Username    tester

1) Name   2) Time zone   3) Language   4) Add an SSH key   5) Remove an SSH key   d) Deploy   q) Quit" ]
    [ ! -e "$LOG/deploy" ]
}

@test "menu: an empty line, or the end of what's typed, leaves too" {
    menu "" 2 Asia/Tokyo
    [ "$status" -eq 0 ]
    [ ! -e "$own" ]
    run "$settings" </dev/null
    [ "$status" -eq 0 ]
    [ "$(grep -c '^1) Name' <<<"$output")" -eq 1 ]
}

@test "menu: each setting, one after the other, and the list shows each change" {
    menu 1 Someone 2 Asia/Tokyo 3 pt_BR 4 "$KEY2" 5 1 q
    [ "$status" -eq 0 ]
    [ "$(own)" = "$(jq -nc --arg key "$KEY2" '{ userDescription: "Someone", timeZone: "Asia/Tokyo", defaultLocale: "pt_BR.UTF-8", sshAuthorizedKeys: [$key] }')" ]
    [ "$(grep -c '^Saved for this machine' <<<"$output")" -eq 5 ]
    [ "$(grep -c '^1) Name' <<<"$output")" -eq 6 ]
    [ "$(grep '^Time zone' <<<"$output" | tail -n 1)" = "Time zone   Asia/Tokyo" ]
    [ "$(grep '^SSH keys' <<<"$output" | tail -n 1)" = "SSH keys    1) ssh-ed25519 AAAAC3NzaC1lZDI1..." ]
}

@test "menu: a value that's refused is said, and the menu goes on" {
    menu 2 Nowhere 1 "" 3 xx 4 nope 5 9 2 Asia/Tokyo q
    [ "$status" -eq 0 ]
    [[ $output == *"'Nowhere' isn't a time zone"* ]]
    [[ $output == *"the name can't be empty"* ]]
    [[ $output == *"'xx' isn't a language"* ]]
    [[ $output == *"that isn't an SSH public key"* ]]
    [[ $output == *"there's no key 9"* ]]
    [ "$(own)" = '{"timeZone":"Asia/Tokyo"}' ]
}

@test "menu: what isn't a choice is said, and asked again" {
    menu x 7 q
    [ "$status" -eq 0 ]
    [ "$(grep -c '^Not one of the choices\.$' <<<"$output")" -eq 2 ]
    [ "$(grep -c '^1) Name' <<<"$output")" -eq 3 ]
}

@test "menu: what's typed ending at a value changes nothing" {
    local choice
    for choice in 1 2 3 4 5; do
        menu "$choice"
        [ "$status" -eq 0 ]
    done
    [ ! -e "$own" ]
    shared_untouched
}

@test "menu: d deploys, and that's the end of it" {
    menu 2 Asia/Tokyo d 2 Europe/Paris
    [ "$status" -eq 0 ]
    [ "$(cat "$LOG/deploy")" = "deploy " ]
    [ "$(own .timeZone)" = '"Asia/Tokyo"' ]
}

@test "menu: --all goes for what it saves too" {
    run "$settings" --all < <(printf '%s\n' 2 Asia/Tokyo q)
    [ "$status" -eq 0 ]
    [ "$(jq -r .timeZone "$shared")" = Asia/Tokyo ]
    [ ! -e "$own" ]
}

# --- the folder under its old name ---

@test "a machine that still has the repo as ~/nixos: saved there, and named so" {
    mv "$repo" "$HOME/nixos"
    run "$settings" timezone America/Sao_Paulo
    [ "$status" -eq 0 ]
    [ "$output" = "Saved for this machine (~/nixos/hosts/$host/user.json). Run \`deploy\` to apply it." ]
    [ "$(jq -c . "$HOME/nixos/hosts/$host/user.json")" = '{"timeZone":"America/Sao_Paulo"}' ]
    [ ! -e "$repo" ]
}

@test "with both folders, ~/succubi-os is the one saved into" {
    mkdir -p "$HOME/nixos/hosts/$host"
    cp "$shared" "$HOME/nixos/user.json"
    run "$settings" timezone America/Sao_Paulo
    [ "$output" = "Saved for this machine (~/succubi-os/hosts/$host/user.json). Run \`deploy\` to apply it." ]
    [ "$(own)" = '{"timeZone":"America/Sao_Paulo"}' ]
    [ ! -e "$HOME/nixos/hosts/$host/user.json" ]
}
