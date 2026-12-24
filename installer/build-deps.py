#!/usr/bin/env python3
"""What the install stick has to hold for an install to build nothing from
source and download nothing (installer/default.nix runs this at build time).

The stick holds the core system of every machine in hosts/, built. A machine
being installed is never exactly one of those: its user, name, disk and
keyboard are its own, so a few hundred small derivations (its /etc, its
units, its initrd, its home-manager generation, ...) are built on the spot.
Those builds need their tools (a shell, coreutils, perl, the compiler
wrapper that nixpkgs' runCommand lists, ...), which a system doesn't keep
once it's built.

To know which: each machine comes here twice, as it is and as a "twin" with
another user, name, disk, keyboard and initrd modules. The derivations only
the twin has are the ones an install would build. What goes on the stick is
what they're built from: the outputs of the derivations both have, and the
source files they name.

Usage: build-deps.py PAIRS.json
  PAIRS.json  [{"built": "/nix/store/...drv", "twin": "/nix/store/...drv"}, ...]
Prints {"outputs": [{"drv", "output", "path"}], "sources": [path]}.
"""

import json
import sys


def strings(text, pos):
    """A list of strings, ["a","b"], starting at text[pos]: (list, end)."""
    assert text[pos] == "[", text[pos : pos + 20]
    pos += 1
    found = []
    while text[pos] != "]":
        if text[pos] == ",":
            pos += 1
        value, pos = string(text, pos)
        found.append(value)
    return found, pos + 1


def string(text, pos):
    """A quoted string starting at text[pos]: (value, end)."""
    assert text[pos] == '"', text[pos : pos + 20]
    end = pos + 1
    # Store paths and output names have no escapes; the general case is
    # only here so a strange one fails loudly instead of misparsing.
    while text[end] != '"':
        if text[end] == "\\":
            raise ValueError(f"an escape where a store path was expected, at {pos}")
        end += 1
    return text[pos + 1 : end], end + 1


def parse(path):
    """A .drv file's outputs {name: path}, input derivations {drv: [output]}
    and input sources [path]. Only its first three lists are read: the
    builder, its arguments and the environment that follow don't matter."""
    with open(path, encoding="utf-8", errors="surrogateescape") as file:
        text = file.read()
    start = "Derive(["
    if not text.startswith(start):
        raise ValueError(f"{path}: not a derivation this script can read")
    pos = len(start)
    outputs = {}
    while text[pos] != "]":
        if text[pos] == ",":
            pos += 1
        assert text[pos] == "("
        name, pos = string(text, pos + 1)
        out, pos = string(text, pos + 1)
        outputs[name] = out
        # The hash algorithm and the hash, of fixed-output derivations.
        _, pos = string(text, pos + 1)
        _, pos = string(text, pos + 1)
        assert text[pos] == ")"
        pos += 1
    pos += 2  # "],"
    assert text[pos] == "["
    pos += 1
    inputs = {}
    while text[pos] != "]":
        if text[pos] == ",":
            pos += 1
        assert text[pos] == "("
        drv, pos = string(text, pos + 1)
        wanted, pos = strings(text, pos + 1)
        inputs[drv] = wanted
        assert text[pos] == ")"
        pos += 1
    sources, pos = strings(text, pos + 2)
    return outputs, inputs, sources


class Graph:
    def __init__(self):
        self.parsed = {}

    def drv(self, path):
        if path not in self.parsed:
            self.parsed[path] = parse(path)
        return self.parsed[path]

    def closure(self, root):
        seen = set()
        todo = [root]
        while todo:
            path = todo.pop()
            if path in seen:
                continue
            seen.add(path)
            todo.extend(self.drv(path)[1])
        return seen


def main():
    with open(sys.argv[1], encoding="utf-8") as file:
        pairs = json.load(file)
    graph = Graph()
    outputs = {}
    sources = set()
    for pair in pairs:
        rebuilt = graph.closure(pair["twin"]) - graph.closure(pair["built"])
        for drv in rebuilt:
            _, inputs, drv_sources = graph.drv(drv)
            sources.update(drv_sources)
            for dep, wanted in inputs.items():
                if dep in rebuilt:
                    continue
                for name in wanted:
                    path = graph.drv(dep)[0][name]
                    # An output with no fixed path (content-addressed):
                    # nothing to put on the stick by name.
                    if path:
                        outputs[path] = {"drv": dep, "output": name, "path": path}
    json.dump(
        {"outputs": [outputs[path] for path in sorted(outputs)], "sources": sorted(sources)},
        sys.stdout,
        indent=1,
    )


if __name__ == "__main__":
    main()
