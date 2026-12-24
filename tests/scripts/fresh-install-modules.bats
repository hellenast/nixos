#!/usr/bin/env bats
# fresh-install.sh's module picker, on a copy of the OS's own module
# lists and machines ($REPO), standing in for a config repo too: the
# dependencies it follows, what it writes to a machine's disabledModules,
# and that the lists, the installer's rules and every machine in hosts/
# still agree with each other.

load helpers

setup() {
    common_setup
    cp -r --no-preserve=mode "$REPO" "$T/config"
    everything_on
    : >"$T/key"
}

# `all`: hosts/example with every module on (`disabledModules = [ ];`),
# what most of these tests start from. hosts/example itself is the
# machine with some left out.
everything_on() {
    mkdir -p "$T/config/hosts/all"
    awk '
        /^[[:space:]]*disabledModules = \[/ { print "  disabledModules = [ ];"; if (!/\];/) skip = 1; next }
        skip { if (/\];/) skip = 0; next }
        { print }
    ' "$REPO/hosts/example/variables.nix" >"$T/config/hosts/all/variables.nix"
}

# mod HOST CODE [ARGS]: runs CODE with the installer loaded on the copy,
# HOST picked, its modules read and the starting selection made, with an
# age key in hand. NOKEY=1 for an install without one, NOSECRETS=1 for a
# config that has no secrets to have a key for, CONFIG=mine for the config
# repo own_config makes instead of the copy.
mod() {
    local host=$1 code=$2 key="\$T/key" recipients=age1made-up
    shift 2
    if [[ -n ${NOKEY-} ]]; then key=''; fi
    if [[ -n ${NOSECRETS-} ]]; then recipients=''; fi
    run bash -c "source \"\$FRESH_INSTALL\"; source '$BATS_TEST_DIRNAME/installer-stubs.bash'
                 WORK=\$T CONFIG_DIR=\$T/${CONFIG:-config} OS_DIR=\$T/config HOST=$host AGE_KEY=$key
                 RECIPIENTS=$recipients
                 load_modules; init_selection; $code" _ "$@"
}

hosts() { ls "$T/config/hosts"; }

# A machine of the test's own, from hosts/example's settings, with this
# disabledModules list (the lines between the brackets).
machine() {
    mkdir -p "$T/config/hosts/test"
    awk -v list="$1" '
        /^[[:space:]]*disabledModules = \[/ { print "  disabledModules = ["; printf "%s", list; print "  ];"; skip = 1 }
        skip { if (/\];/) skip = 0; next }
        { print }
    ' "$T/config/hosts/example/variables.nix" >"$T/config/hosts/test/variables.nix"
}

# --- The repo's lists and the installer's rules ----------------------

@test "catalog: both module lists are read, in groups" {
    mod all 'echo "count=${#MOD_KEYS[@]}"; module_groups
               echo "steam=${MOD_GROUP[gaming/steam.nix]}"; echo "zen=${MOD_GROUP[home/apps/zen.nix]}"'
    [ "$status" -eq 0 ]
    count=$(grep -cE '^\s*\./[^ #]+\.nix' "$REPO/modules/default.nix" "$REPO/modules/home/default.nix" | awk -F: '{ n += $2 } END { print n }')
    [[ $output == *"count=$count"* ]]
    [[ $output == *"steam=Gaming"* ]]
    [[ $output == *"zen=Home (home-manager)"* ]]
    [[ $output == *"Network"* ]]
}

@test "catalog: the required modules and the dependency rules only name modules in the lists" {
    mod all 'for module in "${REQUIRED_MODULES[@]}" "${!MODULE_NEEDS[@]}" ${MODULE_NEEDS[@]} "$SECRETS_MODULE"; do
                   if [[ -z ${MOD_FILE[$module]-} ]]; then echo "not in the lists: $module"; fi
               done'
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "catalog: every module the picker offers has a description in docs/modules.md" {
    mod all 'for module in "${MOD_KEYS[@]}"; do
                   if [[ -z ${MOD_DESC[$module]-} ]]; then echo "no description: $module"; fi
               done'
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "every machine: disabledModules only names modules in the lists" {
    for host in $(hosts); do
        mod "$host" 'disabled=$(host_eval v.disabledModules)
                     for module in $disabled; do
                         if [[ -z ${MOD_FILE[$module]-} ]]; then echo "$HOST: not in the lists: $module"; fi
                     done'
        [ "$status" -eq 0 ]
        [ -z "$output" ]
    done
}

@test "every machine: nothing is on without what it needs, and nothing required is off" {
    for host in $(hosts); do
        mod "$host" 'for module in "${MOD_KEYS[@]}"; do
                         if [[ ${MOD_ON[$module]} != "${MOD_REPO[$module]}" ]]; then
                             echo "$HOST: $module is ${MOD_REPO[$module]} in the repo, ${MOD_ON[$module]} once the rules are applied"
                         fi
                     done'
        [ "$status" -eq 0 ]
        [ -z "$output" ]
    done
}

@test "every machine: writing back an unchanged selection changes nothing" {
    # The machines the OS has, not everything_on's.
    rm -r "$T/config/hosts/all"
    for host in $(hosts); do
        mod "$host" 'apply_modules; cmp "$(host_file)" "$REPO/hosts/$HOST/variables.nix"'
        [ "$status" -eq 0 ]
    done
}

@test "every machine: everything on, then written, leaves an empty list" {
    for host in $(hosts); do
        mod "$host" 'for module in "${MOD_KEYS[@]}"; do switch_module "$module" 1 quiet; done
                     apply_modules; modules_off; grep -c "disabledModules = \[ \];" "$(host_file)"'
        [ "$status" -eq 0 ]
        [ "$output" = 1 ]
    done
}

# --- switch_module ---------------------------------------------------

@test "switch_module: off takes what needs it along, and says so" {
    mod all 'switch_module gaming/steam.nix 0; modules_off'
    [ "$status" -eq 0 ]
    [[ $output == *"Also switched off, as they need gaming/steam: gaming/trainers, gaming/vr"* ]]
    [ "$(tail -n 3 <<<"$output")" = $'gaming/steam.nix\ngaming/trainers.nix\ngaming/vr.nix' ]
}

@test "switch_module: on brings what it needs, and only that" {
    mod all 'switch_module gaming/steam.nix 0 quiet; switch_module gaming/vr.nix 1; modules_off'
    [ "$status" -eq 0 ]
    [[ $output == *"Also switched on, as gaming/vr needs it: gaming/steam"* ]]
    [ "$(tail -n 1 <<<"$output")" = gaming/trainers.nix ]
}

@test "switch_module: the Windows VM and its audio routing go together, and need PipeWire" {
    mod all 'switch_module desktop/audio.nix 0 quiet; modules_off; echo --
               switch_module virtualisation/windows-vm.nix 1 quiet; modules_off; echo --
               switch_module virtualisation/audio-routing.nix 0 quiet; modules_off'
    [ "$status" -eq 0 ]
    # The soundboard needs PipeWire too, so it goes off with it, and stays
    # off when the VM brings PipeWire back: nothing needs the soundboard.
    [ "$output" = $'desktop/audio.nix\ndesktop/soundpad.nix\nvirtualisation/windows-vm.nix\nvirtualisation/audio-routing.nix\n--\ndesktop/soundpad.nix\n--\ndesktop/soundpad.nix\nvirtualisation/windows-vm.nix\nvirtualisation/audio-routing.nix' ]
}

@test "switch_module: a required module stays on" {
    mod all 'switch_module system/boot.nix 0; switch_module home/hyprland.nix 0 quiet; modules_off'
    [ "$status" -eq 0 ]
    [[ $output == *"system/boot can't be left out"* ]]
    [[ $output != *$'\n'"system/boot.nix"* ]]
    [[ $output != *"home/hyprland.nix"* ]]
}

@test "switch_module: a module switched to what it already is changes nothing" {
    mod example 'before=$(modules_off); switch_module gaming/steam.nix 1; switch_module gaming/vr.nix 0
                        [[ $before == "$(modules_off)" ]] && echo same'
    [ "$output" = same ]
}

# --- Without the age key ---------------------------------------------

@test "no age key: the secrets and what needs them are off, and can't be switched on" {
    NOKEY=1 mod all 'modules_off; echo --
                       switch_module system/secrets.nix 1; switch_module network/protonvpn.nix 1
                       for module in "${MOD_KEYS[@]}"; do switch_module "$module" 1 quiet; done
                       echo --; modules_off'
    [ "$status" -eq 0 ]
    off=$'system/secrets.nix\nnetwork/protonvpn.nix'
    [[ $output == "$off"$'\n--\n'* ]]
    [[ $output == *"system/secrets can't be installed: no age key found."* ]]
    [[ $output == *"network/protonvpn can't be installed: it needs system/secrets (no age key found)."* ]]
    [[ $output == *$'\n--\n'"$off" ]]
}

@test "no age key: the list written says why each one is left out" {
    NOKEY=1 mod all 'apply_modules; sed -n "/disabledModules = \[/,/\];/p" "$(host_file)"'
    [ "$status" -eq 0 ]
    [[ $output == *'"system/secrets.nix"  # no age key found'* ]]
    [[ $output == *'"network/protonvpn.nix"  # needs system/secrets'* ]]
    [ "$(wc -l <<<"$output")" -eq 4 ]
}

@test "no secrets in the config: the same modules are off, and the list says that's why" {
    NOKEY=1 NOSECRETS=1 mod all 'switch_module system/secrets.nix 1; apply_modules; sed -n "/disabledModules = \[/,/\];/p" "$(host_file)"'
    [ "$status" -eq 0 ]
    [[ $output == *"system/secrets can't be installed: this config has no secrets yet."* ]]
    [[ $output == *'"system/secrets.nix"  # this config has no secrets yet'* ]]
    [[ $output == *'"network/protonvpn.nix"  # needs system/secrets'* ]]
}

# --- init_selection --------------------------------------------------

@test "init_selection: a list edited by hand into something inconsistent is put right" {
    machine $'    "gaming/steam.nix"\n    "system/boot.nix"\n'
    mod test 'modules_off'
    [ "$status" -eq 0 ]
    [ "$output" = $'gaming/steam.nix\ngaming/trainers.nix\ngaming/vr.nix' ]
}

@test "init_selection: r in the picker goes back to the repo's selection" {
    mod example 'before=$(modules_off)
                        for module in "${MOD_KEYS[@]}"; do switch_module "$module" 1 quiet; done
                        [[ -z $(modules_off) ]] || exit 9
                        pick_modules >/dev/null < <(printf "r\n\n\n\n\n\n\n\n")
                        [[ $before == "$(modules_off)" ]] && echo same'
    [ "$output" = same ]
}

# --- apply_modules ---------------------------------------------------

@test "apply_modules: an entry back on goes with the comments above it; the rest stays" {
    machine $'    # Not here: no Razer keypad.\n    # (It stays with the desktop.)\n    "gaming/openrazer.nix"\n    # A note about nothing in particular.\n\n    "gaming/vr.nix"  # no GPU for it\n    "some/other-file.nix"  # not a module the picker knows\n'
    mod test 'switch_module gaming/openrazer.nix 1; switch_module apps/ai.nix 0; apply_modules
              sed -n "/disabledModules = \[/,/\];/p" "$(host_file)"'
    [ "$status" -eq 0 ]
    [ "$output" = $'  disabledModules = [\n    # A note about nothing in particular.\n\n    "gaming/vr.nix"  # no GPU for it\n    "some/other-file.nix"  # not a module the picker knows\n    "apps/ai.nix"\n  ];' ]
}

@test "apply_modules: a list on one line" {
    mod all 'switch_module gaming/vr.nix 0; apply_modules; sed -n "/disabledModules = \[/,/\];/p" "$(host_file)"'
    [ "$status" -eq 0 ]
    [ "$output" = $'  disabledModules = [\n    "gaming/vr.nix"\n  ];' ]

    everything_on
    sed -i 's|^  disabledModules = \[ \];|  disabledModules = [ "gaming/vr.nix" "keep/this.nix" ];|' "$T/config/hosts/all/variables.nix"
    mod all 'switch_module gaming/vr.nix 1; apply_modules; sed -n "/disabledModules = \[/,/\];/p" "$(host_file)"'
    [ "$output" = $'  disabledModules = [\n    "keep/this.nix"\n  ];' ]
}

@test "apply_modules: the rest of the file is left as it was" {
    mod example 'switch_module gaming/steam.nix 0 quiet; apply_modules
                        diff <(sed "/disabledModules = \[/,/\];/d" "$REPO/hosts/$HOST/variables.nix") \
                             <(sed "/disabledModules = \[/,/\];/d" "$(host_file)") && echo same'
    [ "$output" = same ]
}

@test "apply_modules: a machine without the list stops, with its file untouched" {
    sed -i '/disabledModules = \[/,/\];/d' "$T/config/hosts/example/variables.nix"
    cp "$T/config/hosts/example/variables.nix" "$T/before"
    run bash -c "source \"\$FRESH_INSTALL\"; WORK=\$T CONFIG_DIR=\$T/config OS_DIR=\$T/config HOST=example
                 parse_imports \"\$CONFIG_DIR/modules/default.nix\" '' System
                 for module in \"\${MOD_KEYS[@]}\"; do MOD_ON[\$module]=1; done
                 apply_modules"
    [ "$status" -ne 0 ]
    [[ $output == *"Couldn't find the disabledModules list"* ]]
    cmp "$T/before" "$T/config/hosts/example/variables.nix"
}

# --- pick_modules, answered from a file ------------------------------

@test "pick_modules: numbers, ranges, a, n, b and Enter" {
    # The groups come in the lists' order: System first, then Desktop
    # session. In System, 1 is system/branding and 2 system/hardware:
    # both off, then (after n in the next group, and b) both on again
    # and 1 off.
    mod all 'pick_modules >/dev/null < <(printf "%s\n" "1 2" "" "n" "b" "1-2, 1" "" "" "" "" "" "" ""); modules_off'
    [ "$status" -eq 0 ]
    first=$(sed -n '1p' <<<"$output")
    [ "$first" = system/branding.nix ]
    # Everything in Desktop session that isn't required, and what needs
    # any of it.
    for module in desktop/audio.nix desktop/thunar.nix desktop/flatpak.nix desktop/macropad.nix desktop/soundpad.nix \
        apps/amazfit.nix gaming/roblox.nix virtualisation/windows-vm.nix virtualisation/audio-routing.nix; do
        grep -qx "$module" <<<"$output"
    done
    ! grep -q '^desktop/session.nix$\|^desktop/caelestia.nix$\|^gaming/steam.nix$' <<<"$output"
}

@test "pick_modules: a in a group switches on what it can; what isn't understood is said" {
    NOKEY=1 mod example 'pick_modules 2>&1 >/dev/null < <(printf "%s\n" "n" "b" "a what 99" "" "" "" "" "" "" ""); modules_off | grep "^system/"'
    [[ $output == *"Not understood: what"* ]]
    [[ $output == *"There's no number 99 in this group."* ]]
    [ "$(grep -c '^system/' <<<"$output")" -eq 1 ]
    [[ $output == *"system/secrets.nix"* ]]
}

@test "pick_modules: running out of answers stops it" {
    mod all 'pick_modules >/dev/null < <(printf "\n\n"); echo not reached'
    [ "$status" -ne 0 ]
    [[ $output == *"No input, aborting."* ]]
    [[ $output != *"not reached"* ]]
}

@test "module_changes: what's left out, and what's back in" {
    mod all 'module_changes'
    [ "$output" = "none left out" ]
    mod example 'switch_module network/tor.nix 1 quiet; switch_module gaming/steam.nix 0 quiet; module_changes'
    [[ $output == "left out: "*"gaming/steam, "*"; back in: network/tor" ]]
    [[ $output != *"left out: "*"network/tor,"* ]]
}

@test "switch_module: says what else it switched, one module or several" {
    mod all 'switch_module virtualisation/audio-routing.nix 0 quiet; switch_module desktop/audio.nix 0 quiet
               switch_module virtualisation/audio-routing.nix 1'
    [[ $output == *"Also switched on, as virtualisation/audio-routing needs them: desktop/audio, virtualisation/windows-vm"* ]]
    mod all 'switch_module home/apps/vesktop.nix 0'
    [[ $output == *"Also switched off, as it needs home/apps/vesktop: network/tor"* ]]
}

@test "show_modules: on a narrow terminal, the descriptions are left out" {
    stub tput 'echo 45'
    PATH="$STUBS:$PATH" mod all 'show_modules Gaming "Gaming (1/1)"'
    [[ $output == *"gaming/steam"* ]]
    [ "$(grep -c 'gaming/steam' <<<"$output")" -eq 1 ]
    ! grep -E 'gaming/steam +[^ ]' <(sed 's/\x1b\[[0-9;]*m//g' <<<"$output")
}

@test "pick_modules: q stops the install" {
    mod all 'pick_modules < <(printf "q\n"); echo not reached'
    [ "$status" -eq 1 ]
    [[ $output == *"Aborted; nothing was written."* ]]
    [[ $output != *"not reached"* ]]
}

# --- A config repo's own modules -------------------------------------

# A config repo next to the OS, with a machine (box, everything on) and
# modules of its own, listed as the OS lists its own.
own_config() {
    mkdir -p "$T/mine/hosts/box" "$T/mine/modules/home"
    cp "$T/config/hosts/all/variables.nix" "$T/mine/hosts/box/variables.nix"
    cat >"$T/mine/modules/default.nix" <<'NIX'
# Not in the list: above it.
{
  imports = [
    # --- Mine ---
    # A server of my own
    # (docs/mine.md).
    ./apps/mine.nix # needs: system/secrets.nix desktop/audio.nix
    ./apps/plain.nix

    # The OS has one by this name already.
    ./gaming/steam.nix
    # ./apps/off.nix
  ];
}
NIX
    cat >"$T/mine/modules/home/default.nix" <<'NIX'
{ ... }:
{
  imports = [
    # Dotfiles of mine.
    ./dots.nix
  ];
}
NIX
}

@test "a config's own modules: listed after the OS's, in their groups, with the comment above as description" {
    own_config
    CONFIG=mine mod box 'echo "count=${#MOD_KEYS[@]}"; module_groups | tail -n 2
                           echo "mine=${MOD_GROUP[apps/mine.nix]}: ${MOD_DESC[apps/mine.nix]}"
                           echo "plain=${MOD_GROUP[apps/plain.nix]}: ${MOD_DESC[apps/plain.nix]-}"
                           echo "dots=${MOD_GROUP[home/dots.nix]}: ${MOD_DESC[home/dots.nix]}"
                           echo "steam=${MOD_GROUP[gaming/steam.nix]} ${MOD_FILE[gaming/steam.nix]}"
                           echo "off=${MOD_FILE[apps/off.nix]-none}"'
    [ "$status" -eq 0 ]
    count=$(grep -cE '^\s*\./[^ #]+\.nix' "$REPO/modules/default.nix" "$REPO/modules/home/default.nix" | awk -F: '{ n += $2 } END { print n }')
    [[ $output == *"count=$((count + 3))"* ]]
    [[ $output == *$'Mine\nThis config\'s own (home-manager)'* ]]
    [[ $output == *"mine=Mine: A server of my own (docs/mine.md)."* ]]
    [[ $output == *"plain=Mine: "$'\n'* ]]
    [[ $output == *"dots=This config's own (home-manager): Dotfiles of mine."* ]]
    # The OS's, in the OS's list.
    [[ $output == *"steam=Gaming $T/config/modules/default.nix"* ]]
    [[ $output == *"off=none"* ]]
}

@test "a config's own modules: \"# needs:\" is followed like the OS's own rules" {
    own_config
    CONFIG=mine mod box 'echo "needs=${MODULE_NEEDS[apps/mine.nix]}"
                           switch_module desktop/audio.nix 0 quiet; modules_off; echo --
                           switch_module apps/mine.nix 1 quiet; modules_off; echo --'
    [ "$status" -eq 0 ]
    [[ $output == *"needs=system/secrets.nix desktop/audio.nix"* ]]
    [[ $output == *$'desktop/audio.nix\n'*$'apps/mine.nix\n--\n'* ]]
    # Back on, it brought PipeWire back with it.
    after=${output#*$'\n--\n'}
    [[ $after != *desktop/audio.nix* && $after != *apps/mine.nix* ]]
}

@test "a config's own modules: without the age key, one that needs the secrets is off, and written as left out" {
    own_config
    CONFIG=mine NOKEY=1 mod box 'modules_off; apply_modules; sed -n "/disabledModules = \[/,/\];/p" "$(host_file)"'
    [ "$status" -eq 0 ]
    [[ $output == *$'system/secrets.nix\n'*'apps/mine.nix'* ]]
    [[ $output == *'"apps/mine.nix"  # needs system/secrets'* ]]
    [[ $output != *'"apps/plain.nix"'* ]]
}
