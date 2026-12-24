#!/usr/bin/env python3
"""Would these derivations build with no network, from a given set of store
paths alone? tests/offline-install.sh asks it of the live stick: the paths
are what the ISO holds, the derivations what an install builds.

    offline-install.py PATHS DRV...

PATHS is a file listing store paths, one a line. Each DRV is followed down
through what it's built from: a derivation whose outputs are all in PATHS
needs nothing more; one that isn't has to be built, so the same is asked of
its inputs. What ends the search badly is a download (a fixed-output
derivation, such as a source tarball) or a source file that PATHS doesn't
have: those are printed, and the exit status is 1.

Derivations are read as Nix writes them (ATerm: Derive([outputs],
[input derivations],[input sources],...)), which is all the store has of
them offline too.
"""
import re
import sys

held = set(open(sys.argv[1]).read().split())
parsed = {}
to_build, downloads, sources = [], {}, {}


def parse(drv):
    """(outputs by name, {input drv: [outputs wanted]}, input sources, fixed-output?)"""
    if drv in parsed:
        return parsed[drv]
    text = open(drv).read()
    outs = re.match(r"Derive\(\[(.*?)\],\[", text, re.S).group(1)
    outputs = dict(re.findall(r'\("([^"]*)","([^"]*)","[^"]*","[^"]*"\)', outs))
    # A fixed-output derivation names its output's hash up front.
    fixed = bool(re.search(r'\("out","[^"]*","[^"]+","[^"]+"\)', outs))
    rest = text[text.index("],[") + 2:]
    depth = 0
    for end, char in enumerate(rest):
        depth += (char == "[") - (char == "]")
        if depth == 0:
            break
    inputs = {drv: re.findall(r'"([^"]+)"', wanted)
              for drv, wanted in re.findall(r'\("([^"]+\.drv)",\[([^\]]*)\]\)', rest[:end + 1])}
    after = rest[end + 2:]
    srcs = re.findall(r'"([^"]+)"', after[:after.index("]") + 1])
    parsed[drv] = (outputs, inputs, srcs, fixed)
    return parsed[drv]


def need(drv, wanted_by, seen=set()):
    if drv in seen:
        return
    seen.add(drv)
    outputs, inputs, srcs, fixed = parse(drv)
    if all(path in held for path in outputs.values()):
        return
    if fixed:
        downloads[drv] = wanted_by
        return
    to_build.append(drv)
    for src in srcs:
        if src not in held:
            sources[src] = drv
    for input_drv, wanted in inputs.items():
        if any(parse(input_drv)[0][output] not in held for output in wanted):
            need(input_drv, drv)


def name(path):
    return path.split("-", 1)[1]


for drv in sys.argv[2:]:
    need(drv, drv)
print(f"{len(to_build)} derivations to build, from what's held.")
for drv, wanted_by in downloads.items():
    print(f"!! a download: {name(drv)} (for {name(wanted_by)})")
for src, wanted_by in sources.items():
    print(f"!! not held: {src} (for {name(wanted_by)})")
sys.exit(1 if downloads or sources else 0)
