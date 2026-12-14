# Sourced after fresh-install.sh by the module tests (fresh-install-modules.bats),
# where there's no nix to ask: host_eval answers the one question
# load_modules has, the machine's disabledModules, by reading the list
# from its variables.nix. Anything else fails, as a variables.nix that
# doesn't evaluate would.
host_eval() {
    case $1 in
        *v.disabledModules*)
            awk '/^[[:space:]]*disabledModules = \[/ { on = 1 } on { print } on && /\];/ { exit }' "$(host_file)" |
                sed 's/#.*//' | grep -oE '"[^"]+"' | tr -d '"' || true
            ;;
        *) return 1 ;;
    esac
}

# The modules switched on, or off, one per line, in the catalog's order.
modules_on() { modules_at 1; }
modules_off() { modules_at 0; }
modules_at() {
    local module
    for module in "${MOD_KEYS[@]}"; do
        if [[ ${MOD_ON[$module]} == "$1" ]]; then printf '%s\n' "$module"; fi
    done
}
