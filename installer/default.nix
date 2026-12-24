# The install stick's two ISOs, for flake.nix: `live`, this config's own
# desktop as a live session with a window that installs it (live.nix), and
# `minimal`, NixOS's text installer with the `fresh-install` command
# (iso.nix). Both are NixOS systems; their config.system.build.isoImage is
# the file prepare-usb.sh writes.
{ inputs, lib, system, hostnames, hostVars, machineParts, nonCoreModules, coreSystem }:

let
  pkgs = inputs.nixpkgs.legacyPackages.${system};

  # --- What the live stick holds besides its own system ---
  #
  # Everything an install copies or builds from, so it needs no internet
  # and compiles nothing.

  # 1. Every machine's core system, as fresh-install.sh installs it
  #    (flake.nix's coreSystems). A machine in hosts/ installed again on
  #    the same hardware is then a plain copy, and any other machine finds
  #    its packages here: the three between them cover AMD and Intel CPUs
  #    and graphics, NVIDIA, laptops and desktops.
  real = hostname: {
    vars = hostVars hostname;
    hardware = ../hosts/${hostname}/hardware-configuration.nix;
  };
  coreSystems = map (hostname: coreSystem (real hostname)) hostnames;

  #    And the script that partitions each one's disk, which disko builds
  #    from the machine's configuration before anything is installed
  #    (fresh-install.sh's `nix run .#disko -- --flake`), with every tool
  #    it runs.
  diskScript = parts:
    let build = (lib.nixosSystem ({ inherit system; } // machineParts parts)).config.system.build;
    in build._cliDestroyFormatMount or build.destroyFormatMount;
  diskScripts = map (hostname: diskScript (real hostname)) hostnames;

  # 2. What the small derivations of a machine that isn't exactly one of
  #    those are built with (build-deps.py has the reasoning). Each machine
  #    again, as someone else's: another user, name, time zone, language,
  #    keyboard, disk, monitors and initrd modules. Only evaluated, to see
  #    which derivations change; never built.
  twin = hostname: {
    vars = hostVars hostname // {
      hostname = "twin";
      username = "twin";
      userDescription = "Twin";
      timeZone = "Europe/Lisbon";
      defaultLocale = "pt_PT.UTF-8";
      sshAuthorizedKeys = [ ];
      sshHostKey = null;
      disk = "/dev/disk/by-id/twin";
      consoleKeyMap = "de";
      keyboardLayout = "de";
      keyboardVariant = "nodeadkeys";
      keyboardModel = "pc105";
      monitors = [ { output = "DP-9"; mode = "preferred"; position = "0x0"; } ];
    };
    hardware = ./twin-hardware.nix;
  };
  # The derivation itself as a file to read, not as something to build.
  drvFile = drv: builtins.unsafeDiscardOutputDependency drv.drvPath;
  buildDepsList = pkgs.runCommand "installer-build-deps.json" {
    nativeBuildInputs = [ pkgs.python3 ];
    pairs = builtins.toJSON (lib.concatMap (hostname: [
      {
        built = drvFile (coreSystem (real hostname));
        twin = drvFile (coreSystem (twin hostname));
      }
      # Another disk is another partitioning script.
      {
        built = drvFile (diskScript (real hostname));
        twin = drvFile (diskScript (twin hostname));
      }
    ]) hostnames);
    passAsFile = [ "pairs" ];
  } ''
    python3 ${./build-deps.py} "$pairsPath" > $out
  '';
  # Read back at evaluation time (the one place this flake builds
  # something in order to evaluate): the list names store paths, and each
  # is tied back to the derivation that makes it, so the ISO's build
  # fetches or builds them like anything else it holds.
  buildDepsFound = builtins.fromJSON (builtins.unsafeDiscardStringContext (builtins.readFile buildDepsList));
  buildDeps =
    map (dep: builtins.appendContext dep.path { ${dep.drv}.outputs = [ dep.output ]; }) buildDepsFound.outputs
    ++ map (source: builtins.appendContext source { ${source}.path = true; }) buildDepsFound.sources;

  # 3. The flake's inputs, every one flake.lock names: evaluating the
  #    config is the first thing an install does, and Nix looks for each
  #    input in the store before downloading it.
  lock = builtins.fromJSON (builtins.readFile ../flake.lock);
  flakeInputs = lib.mapAttrsToList
    (_: node: (builtins.fetchTree (removeAttrs node.locked [ "dir" ])).outPath)
    (lib.filterAttrs (_: node: node ? locked) lock.nodes);

  # The live session's own variables (live-variables.nix), over the shared
  # ones: it isn't a machine in hosts/.
  liveVars = import ../variables.nix // import ./live-variables.nix;
in
{
  live = lib.nixosSystem ({ inherit system; } // (
    let
      # The core's modules, as an installed machine starts with, but for
      # the boot loader and splash: an ISO boots its own way.
      parts = machineParts {
        vars = liveVars;
        hardware = ./live.nix;
        leftOut = nonCoreModules ++ [ "system/boot.nix" ];
      };
    in parts // {
      specialArgs = parts.specialArgs // {
        offlineContents = coreSystems ++ diskScripts ++ buildDeps ++ flakeInputs;
        offlineSystems = coreSystems;
      };
    }
  ));

  minimal = lib.nixosSystem {
    inherit system;
    specialArgs = { inherit inputs; };
    modules = [ ./iso.nix ];
  };
}
