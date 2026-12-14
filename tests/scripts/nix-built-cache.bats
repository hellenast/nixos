#!/usr/bin/env bats
# .github/scripts/nix-built-cache.sh: what check.yml's build jobs keep
# between runs, with a stand-in for nix that has a made-up store.

load helpers

setup() {
    common_setup
    export NIX_BUILT_CACHE=$T/cache GITHUB_OUTPUT=$T/output
    : >"$GITHUB_OUTPUT"
    # The "store": four paths in the system's closure. One from
    # cache.nixos.org, one built here, one built here that refers to
    # another, and one without a signature that's too big to be a build.
    cat >"$T/paths.json" <<'JSON'
{
  "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-glibc": { "narHash": "sha256-AAAA", "narSize": 5000, "references": [], "signatures": ["cache.nixos.org-1:xyz"] },
  "/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-unit": { "narHash": "sha256-BBBB", "narSize": 200, "references": [], "ca": "fixed:r:sha256:1abc" },
  "/nix/store/cccccccccccccccccccccccccccccccc-quickshell": { "narHash": "sha256-CCCC", "narSize": 90000000, "references": ["/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-glibc", "/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-unit"], "deriver": "/nix/store/dddddddddddddddddddddddddddddddd-quickshell.drv", "signatures": [] },
  "/nix/store/eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee-whisper-model": { "narHash": "sha256-EEEE", "narSize": 1600000000, "references": [] }
}
JSON
    stub nix '
        echo "nix $*" >>"$LOG/calls"
        case "$1 $2" in
            "path-info "*) cat "$T/paths.json" ;;
            "store dump-path") echo "the nar of $3" ;;
            *) exit 1 ;;
        esac'
    script=$NIX_BUILT_CACHE_SCRIPT
}

cache() { PATH="$STUBS:$PATH" run bash "$script" "$@"; }
entries() { (cd "$NIX_BUILT_CACHE" && find . -type f | sort); }

@test "nix-built-cache init: an empty binary cache, with the folder for the NARs" {
    cache init
    [ "$status" -eq 0 ]
    [ "$(cat "$NIX_BUILT_CACHE/nix-cache-info")" = $'StoreDir: /nix/store\nPriority: 30' ]
    [ -d "$NIX_BUILT_CACHE/nar" ]
    # Again, on a restored cache, changes nothing.
    echo 'StoreDir: /nix/store' >"$NIX_BUILT_CACHE/nix-cache-info"
    cache init
    [ "$(cat "$NIX_BUILT_CACHE/nix-cache-info")" = 'StoreDir: /nix/store' ]
}

@test "nix-built-cache save: what was built here and is small, each as a NAR and a .narinfo" {
    cache init
    cache save /nix/store/system
    [ "$status" -eq 0 ]
    [[ $output == "2 paths built here, "*" as a cache: 2 new, 0 gone." ]]
    [ "$(entries)" = $'./bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.narinfo\n./cccccccccccccccccccccccccccccccc.narinfo\n./nar/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.nar.zst\n./nar/cccccccccccccccccccccccccccccccc.nar.zst\n./nix-cache-info' ]
    [ "$(zstd -dc "$NIX_BUILT_CACHE/nar/cccccccccccccccccccccccccccccccc.nar.zst")" = 'the nar of /nix/store/cccccccccccccccccccccccccccccccc-quickshell' ]
    [ "$(cat "$NIX_BUILT_CACHE/cccccccccccccccccccccccccccccccc.narinfo")" = 'StorePath: /nix/store/cccccccccccccccccccccccccccccccc-quickshell
URL: nar/cccccccccccccccccccccccccccccccc.nar.zst
Compression: zstd
NarHash: sha256-CCCC
NarSize: 90000000
References: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-glibc bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-unit
Deriver: dddddddddddddddddddddddddddddddd-quickshell.drv' ]
    grep -qx 'CA: fixed:r:sha256:1abc' "$NIX_BUILT_CACHE/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.narinfo"
    grep -qx 'References: ' "$NIX_BUILT_CACHE/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.narinfo"
    [ "$(cat "$GITHUB_OUTPUT")" = 'changed=true' ]
}

@test "nix-built-cache save: nothing new means nothing to save again" {
    cache init
    cache save /nix/store/system
    : >"$GITHUB_OUTPUT"
    rm "$LOG/calls"
    cache save /nix/store/system
    [[ $output == *": 0 new, 0 gone." ]]
    [ "$(cat "$GITHUB_OUTPUT")" = 'changed=false' ]
    ! grep -q 'dump-path' "$LOG/calls"
}

@test "nix-built-cache save: what the system no longer has goes" {
    cache init
    cache save /nix/store/system
    : >"$GITHUB_OUTPUT"
    # quickshell is gone from the system (a new version, say).
    jq 'del(.["/nix/store/cccccccccccccccccccccccccccccccc-quickshell"])' "$T/paths.json" >"$T/paths.new" && mv "$T/paths.new" "$T/paths.json"
    cache save /nix/store/system
    [[ $output == *": 0 new, 1 gone." ]]
    [ "$(entries)" = $'./bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.narinfo\n./nar/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.nar.zst\n./nix-cache-info' ]
    [ "$(cat "$GITHUB_OUTPUT")" = 'changed=true' ]
}

@test "nix-built-cache save: a folder for the NARs that root made is taken back" {
    # What happened on GitHub: Nix's daemon made nar/ when it first looked
    # in the cache, as root, and the save stopped at "Permission denied".
    cache init
    chmod 555 "$NIX_BUILT_CACHE/nar"
    stub sudo 'echo "sudo $*" >>"$LOG/calls"; [ "$1" = chown ] && chmod -R u+w "${@: -1}"'
    cache save /nix/store/system
    [ "$status" -eq 0 ]
    grep -q "^sudo chown -R $(id -u):$(id -g) $NIX_BUILT_CACHE\$" "$LOG/calls"
    [ -f "$NIX_BUILT_CACHE/nar/cccccccccccccccccccccccccccccccc.nar.zst" ]
}

@test "nix-built-cache: anything else is told how to call it" {
    cache
    [ "$status" -eq 2 ]
    [[ $output == *"Usage: nix-built-cache.sh init | save PATH..."* ]]
}
