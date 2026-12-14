#!/usr/bin/env bash
# What a check.yml job built itself, kept between runs.
#
# Most of a machine's system comes from cache.nixos.org, in about five
# minutes. The other half hour of a build job is what that cache doesn't
# have: this repo's own packages and patched ones (quickshell and the
# caelestia shell, Millennium, the Beeper bridges, ai-memory), and some
# nine hundred small derivations that are this configuration's alone
# (units, config files, wrappers). None of it changes from one commit to
# the next unless that commit touches it, and every run built all of it
# again.
#
# So a job keeps those store paths in a folder, as a Nix binary cache of
# its own, which actions/cache saves and brings back; Nix is told to look
# there before building anything (check.yml, extra-substituters). Only
# what was built here and is small: the big paths without a
# cache.nixos.org signature are downloads Nix repacks (a Whisper model,
# Beeper, Unity Hub), quick to fetch again and most of the bytes. That
# keeps a machine's cache to a few hundred MB, where its whole system is
# over 30 GB and GitHub gives a repository 10 GB of cache in all.
#
#   nix-built-cache.sh init         the folder, as an (empty) binary cache
#   nix-built-cache.sh save PATH... PATH's closure's own-built paths into
#                                   it, and out of it whatever no longer
#                                   belongs to that closure
#
# `save` sets the step's output `changed` to true when the folder isn't
# what was restored anymore: only then is it worth saving again.

set -euo pipefail

dir=${NIX_BUILT_CACHE:-$HOME/nix-built}
# A path bigger than this was downloaded, not compiled (see above).
limit=$((100 * 1024 * 1024))

case ${1-} in
    init)
        # nar/ too, now: Nix's daemon makes it when it first looks in the
        # folder, as root, and `save` couldn't write into that one.
        mkdir -p "$dir/nar"
        # Priority: before cache.nixos.org (40), which doesn't have these anyway.
        if [[ ! -f $dir/nix-cache-info ]]; then printf 'StoreDir: /nix/store\nPriority: 30\n' >"$dir/nix-cache-info"; fi
        ;;
    save)
        shift
        # Built here: no signature of cache.nixos.org's. (A path that came
        # back out of this folder has none either, so it stays in.)
        nix path-info --recursive --json --json-format 1 "$@" | jq --argjson limit "$limit" '
            with_entries(select(.value.narSize < $limit
                and (((.value.signatures // []) | any(startswith("cache.nixos.org"))) | not)))' >"$dir/paths.json"
        mapfile -t paths < <(jq -r 'keys[]' "$dir/paths.json")

        # Each one as the two files a binary cache has for a path: its NAR,
        # compressed, and a .narinfo saying what it is and what it refers
        # to. Written here and not with `nix copy`, which only puts a path
        # in a binary cache along with everything it refers to: glibc,
        # bash and the rest of what cache.nixos.org already has.
        # (If root made the folder after all, a restored cache's say, it's
        # taken back first.)
        mkdir -p "$dir/nar" 2>/dev/null || true
        if [[ ! -w $dir/nar || ! -w $dir ]]; then sudo chown -R "$(id -u):$(id -g)" "$dir"; fi
        added=0
        for path in "${paths[@]}"; do
            name=${path#/nix/store/}
            hash=${name%%-*}
            [[ ! -f $dir/$hash.narinfo ]] || continue
            nix store dump-path "$path" | zstd -q -T0 -3 -o "$dir/nar/$hash.nar.zst"
            jq -r --arg path "$path" --arg hash "$hash" '.[$path] |
                "StorePath: \($path)",
                "URL: nar/\($hash).nar.zst",
                "Compression: zstd",
                "NarHash: \(.narHash)",
                "NarSize: \(.narSize)",
                "References: \(.references | map(ltrimstr("/nix/store/")) | join(" "))",
                (if .deriver then "Deriver: \(.deriver | ltrimstr("/nix/store/"))" else empty end),
                (if .ca then "CA: \(.ca)" else empty end)' "$dir/paths.json" >"$dir/$hash.narinfo.new"
            mv "$dir/$hash.narinfo.new" "$dir/$hash.narinfo"
            added=$((added + 1))
        done
        rm -f "$dir/paths.json"

        # What the system no longer has (an older version of a package, a
        # unit that changed) goes, or the folder would only ever grow.
        declare -A wanted=()
        for path in "${paths[@]}"; do
            hash=${path#/nix/store/}
            wanted[${hash%%-*}]=1
        done
        removed=0
        for narinfo in "$dir"/*.narinfo; do
            [[ -e $narinfo ]] || continue
            hash=${narinfo##*/}
            if [[ -z ${wanted[${hash%.narinfo}]-} ]]; then
                rm -f "$dir/$(sed -n 's/^URL: //p' "$narinfo")" "$narinfo"
                removed=$((removed + 1))
            fi
        done

        echo "${#paths[@]} paths built here, $(du -sh "$dir" | cut -f1) as a cache: $added new, $removed gone."
        if ((added || removed)); then changed=true; else changed=false; fi
        if [[ -n ${GITHUB_OUTPUT-} ]]; then echo "changed=$changed" >>"$GITHUB_OUTPUT"; fi
        ;;
    *)
        echo "Usage: nix-built-cache.sh init | save PATH..." >&2
        exit 2
        ;;
esac
