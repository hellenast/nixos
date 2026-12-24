# The flake.lock of a config repo whose one input is this flake at the
# very state `self` is in: what `nix flake lock` would write for
# templates/config, worked out from this repo's own flake.lock instead of
# asked of GitHub. fresh-install.sh builds a machine with it, so an install
# is the OS on the stick whatever GitHub has by then, with no internet; a
# new config repo starts with it as its flake.lock.
#
# Every node of this repo's lock is kept as it is; this flake becomes the
# node "succubi-os", holding what the root held, under a new root. A
# `follows` is a path from the root (a list of input names), so each one
# gains "succubi-os" in front.
#
# From a commit, the node says where GitHub has it, like any lock. From a
# tree with changes that aren't committed there is no commit to name: it
# points at the copy in the store, which only this machine has.
{ lock, self }:
let
  moved = input: if builtins.isList input then [ "succubi-os" ] ++ input else input;
  inputsMoved = node: node // (if node ? inputs then { inputs = builtins.mapAttrs (_: moved) node.inputs; } else { });
  nodes = builtins.mapAttrs (_: inputsMoved) (removeAttrs lock.nodes [ lock.root ]);
  source = { inherit (self) narHash; } // (if self ? lastModified then { inherit (self) lastModified; } else { });
in
builtins.toJSON {
  inherit (lock) version;
  root = "root";
  nodes = nodes // {
    root.inputs.succubi-os = "succubi-os";
    succubi-os = inputsMoved lock.nodes.${lock.root} // {
      locked = source // (
        if self ? rev
        then { type = "github"; owner = "hellenast"; repo = "succubi-os"; inherit (self) rev; }
        else { type = "path"; path = self.outPath; }
      );
      original = { type = "github"; owner = "hellenast"; repo = "succubi-os"; };
    };
  };
}
