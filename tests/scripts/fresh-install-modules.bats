#!/usr/bin/env bats
# fresh-install.sh's module picker, on a copy of the repo's own module
# lists and machines ($REPO): the dependencies it follows, what it writes
# to a machine's disabledModules, and that the repo's lists, the
# installer's rules and every machine in hosts/ still agree with each
# other.

load helpers

setup() {
    common_setup
    cp -r --no-preserve=mode "$REPO" "$T/config"
    everything_on
    : >"$T/key"
}

# The copy's hyena with every module on (`disabledModules = [ ];`): what
# these tests start from, whatever the real desktop leaves out.
everything_on() {
    awk '
        /^[[:space:]]*disabledModules = \[/ { print "  disabledModules = [ ];"; if (!/\];/) skip = 1; next }
        skip { if (/\];/) skip = 0; next }
        { print }
    ' "$REPO/hosts/hyena/variables.nix" >"$T/config/hosts/hyena/variables.nix"
}

# mod HOST CODE [ARGS]: runs CODE with the installer loaded on the copy,
# HOST picked, its modules read and the starting selection made, with an
# age key in hand. NOKEY=1 for an install without one.
mod() {
    local host=$1 code=$2 key="\$T/key"
    shift 2
    if [[ -n ${NOKEY-} ]]; then key=''; fi
    run bash -c "source \"\$FRESH_INSTALL\"; source '$BATS_TEST_DIRNAME/installer-stubs.bash'
                 WORK=\$T CONFIG_DIR=\$T/config HOST=$host AGE_KEY=$key
                 load_modules; init_selection; $code" _ "$@"
}

hosts() { ls "$T/config/hosts"; }

# A machine of the test's own, from hyena-lt-intel's settings, with this
# disabledModules list (the lines between the brackets).
machine() {
    mkdir -p "$T/config/hosts/test"
    awk -v list="$1" '
        /^[[:space:]]*disabledModules = \[/ { print "  disabledModules = ["; printf "%s", list; print "  ];"; skip = 1 }
        skip { if (/\];/) skip = 0; next }
        { print }
    ' "$T/config/hosts/hyena-lt-intel/variables.nix" >"$T/config/hosts/test/variables.nix"
}

# --- The repo's lists and the installer's rules ----------------------

@test "catalog: both module lists are read, in groups" {
    mod hyena 'echo "count=${#MOD_KEYS[@]}"; module_groups
               echo "steam=${MOD_GROUP[gaming/steam.nix]}"; echo "zen=${MOD_GROUP[home/apps/zen.nix]}"'
    [ "$status" -eq 0 ]
    count=$(grep -cE '^\s*\./[^ #]+\.nix' "$REPO/modules/default.nix" "$REPO/modules/home/default.nix" | awk -F: '{ n += $2 } END { print n }')
    [[ $output == *"count=$count"* ]]
    [[ $output == *"steam=Gaming"* ]]
    [[ $output == *"zen=Home (home-manager)"* ]]
    [[ $output == *"Network"* ]]
}

@test "catalog: the required modules and the dependency rules only name modules in the lists" {
    mod hyena 'for module in "${REQUIRED_MODULES[@]}" "${!MODULE_NEEDS[@]}" ${MODULE_NEEDS[@]} "$SECRETS_MODULE"; do
                   if [[ -z ${MOD_FILE[$module]-} ]]; then echo "not in the lists: $module"; fi
               done'
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "catalog: every module the picker offers has a description in docs/modules.md" {
    mod hyena 'for module in "${MOD_KEYS[@]}"; do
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
    # The real desktop's list, not everything_on's.
    cp "$REPO/hosts/hyena/variables.nix" "$T/config/hosts/hyena/variables.nix"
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
    mod hyena 'switch_module gaming/steam.nix 0; modules_off'
    [ "$status" -eq 0 ]
    [[ $output == *"Also switched off, as they need gaming/steam: gaming/trainers, gaming/vr"* ]]
    [ "$(tail -n 3 <<<"$output")" = $'gaming/steam.nix\ngaming/trainers.nix\ngaming/vr.nix' ]
}

@test "switch_module: on brings what it needs, and only that" {
    mod hyena 'switch_module gaming/steam.nix 0 quiet; switch_module gaming/vr.nix 1; modules_off'
    [ "$status" -eq 0 ]
    [[ $output == *"Also switched on, as gaming/vr needs it: gaming/steam"* ]]
    [ "$(tail -n 1 <<<"$output")" = gaming/trainers.nix ]
}

@test "switch_module: the Windows VM and its audio routing go together, and need PipeWire" {
    mod hyena 'switch_module desktop/audio.nix 0 quiet; modules_off; echo --
               switch_module virtualisation/windows-vm.nix 1 quiet; modules_off; echo --
               switch_module virtualisation/audio-routing.nix 0 quiet; modules_off'
    [ "$status" -eq 0 ]
    # The soundboard needs PipeWire too, so it goes off with it, and stays
    # off when the VM brings PipeWire back: nothing needs the soundboard.
    [ "$output" = $'desktop/audio.nix\ndesktop/soundpad.nix\nvirtualisation/windows-vm.nix\nvirtualisation/audio-routing.nix\n--\ndesktop/soundpad.nix\n--\ndesktop/soundpad.nix\nvirtualisation/windows-vm.nix\nvirtualisation/audio-routing.nix' ]
}

@test "switch_module: a required module stays on" {
    mod hyena 'switch_module system/boot.nix 0; switch_module home/hyprland.nix 0 quiet; modules_off'
    [ "$status" -eq 0 ]
    [[ $output == *"system/boot can't be left out"* ]]
    [[ $output != *$'\n'"system/boot.nix"* ]]
    [[ $output != *"home/hyprland.nix"* ]]
}

@test "switch_module: a module switched to what it already is changes nothing" {
    mod hyena-lt-intel 'before=$(modules_off); switch_module gaming/steam.nix 1; switch_module gaming/vr.nix 0
                        [[ $before == "$(modules_off)" ]] && echo same'
    [ "$output" = same ]
}

# --- Without the age key ---------------------------------------------

@test "no age key: the secrets and what needs them are off, and can't be switched on" {
    NOKEY=1 mod hyena 'modules_off; echo --
                       switch_module system/secrets.nix 1; switch_module network/protonvpn.nix 1
                       for module in "${MOD_KEYS[@]}"; do switch_module "$module" 1 quiet; done
                       echo --; modules_off'
    [ "$status" -eq 0 ]
    off=$'system/secrets.nix\napps/ai-memory.nix\nnetwork/protonvpn.nix\nnetwork/home-network.nix'
    [[ $output == "$off"$'\n--\n'* ]]
    [[ $output == *"system/secrets can't be installed: no age key found."* ]]
    [[ $output == *"network/protonvpn can't be installed: it needs system/secrets (no age key found)."* ]]
    [[ $output == *$'\n--\n'"$off" ]]
}

@test "no age key: the list written says why each one is left out" {
    NOKEY=1 mod hyena 'apply_modules; sed -n "/disabledModules = \[/,/\];/p" "$(host_file)"'
    [ "$status" -eq 0 ]
    [[ $output == *'"system/secrets.nix"  # no age key found'* ]]
    [[ $output == *'"network/protonvpn.nix"  # needs system/secrets'* ]]
    [ "$(wc -l <<<"$output")" -eq 6 ]
}

# --- init_selection --------------------------------------------------

@test "init_selection: a list edited by hand into something inconsistent is put right" {
    machine $'    "gaming/steam.nix"\n    "system/boot.nix"\n'
    mod test 'modules_off'
    [ "$status" -eq 0 ]
    [ "$output" = $'gaming/steam.nix\ngaming/trainers.nix\ngaming/vr.nix' ]
}

@test "init_selection: r in the picker goes back to the repo's selection" {
    mod hyena-lt-intel 'before=$(modules_off)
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
    mod hyena 'switch_module gaming/vr.nix 0; apply_modules; sed -n "/disabledModules = \[/,/\];/p" "$(host_file)"'
    [ "$status" -eq 0 ]
    [ "$output" = $'  disabledModules = [\n    "gaming/vr.nix"\n  ];' ]

    everything_on
    sed -i 's|^  disabledModules = \[ \];|  disabledModules = [ "gaming/vr.nix" "keep/this.nix" ];|' "$T/config/hosts/hyena/variables.nix"
    mod hyena 'switch_module gaming/vr.nix 1; apply_modules; sed -n "/disabledModules = \[/,/\];/p" "$(host_file)"'
    [ "$output" = $'  disabledModules = [\n    "keep/this.nix"\n  ];' ]
}

@test "apply_modules: the rest of the file is left as it was" {
    mod hyena-lt-intel 'switch_module gaming/steam.nix 0 quiet; apply_modules
                        diff <(sed "/disabledModules = \[/,/\];/d" "$REPO/hosts/$HOST/variables.nix") \
                             <(sed "/disabledModules = \[/,/\];/d" "$(host_file)") && echo same'
    [ "$output" = same ]
}

@test "apply_modules: a machine without the list stops, with its file untouched" {
    sed -i '/disabledModules = \[/,/\];/d' "$T/config/hosts/hyena-lt-intel/variables.nix"
    cp "$T/config/hosts/hyena-lt-intel/variables.nix" "$T/before"
    run bash -c "source \"\$FRESH_INSTALL\"; WORK=\$T CONFIG_DIR=\$T/config HOST=hyena-lt-intel
                 parse_imports \"\$CONFIG_DIR/modules/default.nix\" '' System
                 for module in \"\${MOD_KEYS[@]}\"; do MOD_ON[\$module]=1; done
                 apply_modules"
    [ "$status" -ne 0 ]
    [[ $output == *"Couldn't find the disabledModules list"* ]]
    cmp "$T/before" "$T/config/hosts/hyena-lt-intel/variables.nix"
}

# --- pick_modules, answered from a file ------------------------------

@test "pick_modules: numbers, ranges, a, n, b and Enter" {
    # The groups come in the lists' order: System first, then Desktop
    # session. In System, 1 is system/branding and 2 system/hardware:
    # both off, then (after n in the next group, and b) both on again
    # and 1 off.
    mod hyena 'pick_modules >/dev/null < <(printf "%s\n" "1 2" "" "n" "b" "1-2, 1" "" "" "" "" "" "" ""); modules_off'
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
    NOKEY=1 mod hyena-lt-intel 'pick_modules 2>&1 >/dev/null < <(printf "%s\n" "n" "b" "a what 99" "" "" "" "" "" "" ""); modules_off | grep "^system/"'
    [[ $output == *"Not understood: what"* ]]
    [[ $output == *"There's no number 99 in this group."* ]]
    [ "$(grep -c '^system/' <<<"$output")" -eq 1 ]
    [[ $output == *"system/secrets.nix"* ]]
}

@test "pick_modules: running out of answers stops it" {
    mod hyena 'pick_modules >/dev/null < <(printf "\n\n"); echo not reached'
    [ "$status" -ne 0 ]
    [[ $output == *"No input, aborting."* ]]
    [[ $output != *"not reached"* ]]
}

@test "module_changes: what's left out, and what's back in" {
    mod hyena 'module_changes'
    [ "$output" = "none left out" ]
    mod hyena-lt-intel 'switch_module network/tor.nix 1 quiet; switch_module gaming/steam.nix 0 quiet; module_changes'
    [[ $output == "left out: "*"gaming/steam, "*"; back in: network/tor" ]]
    [[ $output != *"left out: "*"network/tor,"* ]]
}

@test "switch_module: says what else it switched, one module or several" {
    mod hyena 'switch_module virtualisation/audio-routing.nix 0 quiet; switch_module desktop/audio.nix 0 quiet
               switch_module virtualisation/audio-routing.nix 1'
    [[ $output == *"Also switched on, as virtualisation/audio-routing needs them: desktop/audio, virtualisation/windows-vm"* ]]
    mod hyena 'switch_module home/apps/vesktop.nix 0'
    [[ $output == *"Also switched off, as it needs home/apps/vesktop: network/tor"* ]]
}

@test "show_modules: on a narrow terminal, the descriptions are left out" {
    stub tput 'echo 45'
    PATH="$STUBS:$PATH" mod hyena 'show_modules Gaming "Gaming (1/1)"'
    [[ $output == *"gaming/steam"* ]]
    [ "$(grep -c 'gaming/steam' <<<"$output")" -eq 1 ]
    ! grep -E 'gaming/steam +[^ ]' <(sed 's/\x1b\[[0-9;]*m//g' <<<"$output")
}

@test "pick_modules: q stops the install" {
    mod hyena 'pick_modules < <(printf "q\n"); echo not reached'
    [ "$status" -eq 1 ]
    [[ $output == *"Aborted; nothing was written."* ]]
    [[ $output != *"not reached"* ]]
}
