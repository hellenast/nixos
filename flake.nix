{
  description = "SuccubiOS: NixOS + Hyprland + caelestia-shell + mods";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Declarative Flatpak management, system-wide
    # (modules/desktop/flatpak.nix).
    nix-flatpak.url = "github:gmodena/nix-flatpak";

    # The desktop shell (bar, launcher, lock screen, dynamic theming...) and
    # the CLI that drives it. caelestia-cli isn't referenced directly:
    # caelestia-shell follows it, so the CLI version is pinned here.
    caelestia-shell = {
      url = "github:caelestia-dots/shell";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.quickshell.follows = "quickshell";
    };

    caelestia-cli = {
      url = "github:caelestia-dots/cli";
      inputs.nixpkgs.follows = "nixpkgs";
      # The CLI's own copy of the shell, for the same reason.
      inputs.caelestia-shell.inputs.quickshell.follows = "quickshell";
    };

    # Quickshell, the toolkit caelestia-shell is built on, from its GitHub
    # mirror instead of the shell's default, its author's own git server
    # (git.outfoxxed.me): when that server is down, nothing here evaluates —
    # no deploy, no update. The mirror carries the same commits.
    quickshell = {
      url = "github:quickshell-mirror/quickshell";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Not a flake, just the caelestia dotfiles repo (Hyprland config, fish,
    # Thunar/VSCodium/Zen config, ...). The modules use
    # pieces of it directly, some patched.
    caelestia-dots-src = {
      url = "github:caelestia-dots/caelestia";
      flake = false;
    };

    zen-browser = {
      url = "github:0xc000022070/zen-browser-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    helium-browser = {
      url = "github:oxcl/nix-flake-helium-browser";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Declares the Windows VM (modules/virtualisation/windows-vm.nix) in
    # libvirt, instead of setting it up in virt-manager by hand.
    nixvirt = {
      url = "github:AshleyYakeley/NixVirt";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Decrypts secrets/secrets.yaml at activation
    # (modules/system/secrets.nix), so secrets like the ProtonVPN WireGuard
    # config can live in this repo, encrypted.
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Declarative disk partitioning (modules/system/disko.nix): a
    # from-scratch install is one command from the live ISO instead of
    # cryptsetup/mkfs/mount by hand. Only partitions during a reinstall; on
    # normal rebuilds it just supplies the filesystem config.
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Runs the real Windows (GDK) build of Minecraft Bedrock Edition under
    # steam-run/Proton, with native Xbox sign-in
    # (modules/gaming/minecraft.nix). docs/gaming.md explains why this and
    # not mcpelauncher or Waydroid.
    bedrock-on-linux = {
      url = "github:Wyze3306/BedrockOnLinux";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # ai-memory: long-term memory for Claude Code shared by all the
    # machines, served from the desktop (modules/apps/ai-memory.nix,
    # docs/ai-memory.md). Its NixOS module and package. Its nixpkgs is left
    # its own on purpose: ours links Rust crates against system libraries
    # (libgit2, SQLite, zlib) instead of the copies they bundle, which its
    # build doesn't expect. Its binary is self-contained, so the second
    # nixpkgs is only there while building.
    ai-memory.url = "github:akitaonrails/ai-memory";

    # A weekly index of which nixpkgs package has which file, ready made:
    # what tells a command that isn't installed apart from a typo, and
    # what `, command` (comma) runs one from without installing it
    # (modules/home/terminal.nix). Building the index here instead would
    # take most of an hour and several GiB of RAM at every nixpkgs bump.
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Millennium, the Steam client modding framework the caelestia Steam
    # theme runs under (modules/gaming/steam.nix): nixpkgs' recipe for it,
    # that one file, at a fixed nixpkgs commit. Pinned in the URL, not just
    # in flake.lock, so `nix flake update` leaves it alone: it runs code
    # inside the Steam client, so a bump should mean reading the new
    # version first (docs/deploying.md). Not `pkgs.millennium` for the same
    # reason: that one moves with every nixpkgs bump.
    #
    # The commit is the one that has v3.8.0. Millennium has to keep up with
    # Steam, which updates itself: when the theme stops showing after a
    # Steam update, this is what needs bumping (docs/theming.md).
    millennium-package = {
      url = "https://raw.githubusercontent.com/NixOS/nixpkgs/31764266164a85c347367fba0e9feb6d6ac442c5/pkgs/by-name/mi/millennium/package.nix";
      flake = false;
    };
  };

  outputs = { nixpkgs, home-manager, ... } @ inputs: let
    system = "x86_64-linux";
    inherit (nixpkgs) lib;

    # The machines of a config repo: the folder at `root`, with one machine
    # per folder in its hosts/, and `configInputs`, that repo's own flake
    # inputs. A config repo is a flake of its own with this one as an
    # input (lib.mkFlake, below; templates/ has its skeleton). This repo
    # is still one too: its own hosts/ are built with root = ./.
    #
    # What a config repo may hold, all of it optional but hosts/:
    #   hosts/<name>/     hardware-configuration.nix, variables.nix, user.json
    #   user.json         who uses the machines, when they share it
    #   variables.nix     settings its machines share, over this repo's defaults
    #   modules/          its own modules, listed in modules/default.nix and
    #                     modules/home/default.nix as this repo's are, and
    #                     left out by name in disabledModules the same way
    #   secrets/          its sops secrets (modules/system/secrets.nix)
    machinesOf = { root, configInputs }: let
      # Another repo's, not this one's: what's below under `own` is only
      # looked for there, so this repo's machines are built as ever.
      own = root != ./.;
      ownModules = root + "/modules";
      ownHome = ownModules + "/home";
      hasOwnModules = own && builtins.pathExists (ownModules + "/default.nix");
      hasOwnHome = own && builtins.pathExists (ownHome + "/default.nix");
      userKeys = { username = null; userDescription = null; timeZone = null; defaultLocale = null; sshAuthorizedKeys = null; };
      userOf = file: lib.optionalAttrs (builtins.pathExists file)
        (builtins.intersectAttrs userKeys (builtins.fromJSON (builtins.readFile file)));
    in rec {
      # One configuration per folder in hosts/, named after it. The folder
      # name is also the machine's hostname, so `nixos-rebuild switch --flake
      # .#` (no name after `#`) picks the right one by itself.
      hostnames = lib.optionals (builtins.pathExists (root + "/hosts"))
        (builtins.attrNames (lib.filterAttrs (_: type: type == "directory") (builtins.readDir (root + "/hosts"))));

      # A machine's variables: variables.nix (shared: cursor, first
      # wallpaper, and who uses the machines, which it reads from user.json)
      # overlaid with the machine's own hosts/<name>/user.json, if it has one
      # (who uses that machine: the same settings as user.json, and no
      # others), and its hosts/<name>/variables.nix (hardware, keyboard,
      # monitors, modules left out). In a config repo, its own user.json
      # and variables.nix come between this repo's defaults and the
      # machine's. Passed to every module as plain arguments via
      # specialArgs — see docs/machines.md. fresh-install.sh's host_eval
      # merges them the same way.
      hostVars = hostname:
        import ./variables.nix
        // lib.optionalAttrs own (userOf (root + "/user.json")
          // lib.optionalAttrs (builtins.pathExists (root + "/variables.nix")) (import (root + "/variables.nix")))
        // userOf (root + "/hosts/${hostname}/user.json")
        // import (root + "/hosts/${hostname}/variables.nix")
        // { inherit hostname; };

      # Every module there is, as disabledModules names them
      # ("gaming/vr.nix", "home/apps/zen.nix"): the imports of
      # modules/default.nix and of modules/home/default.nix, here and in
      # the config repo. The second is a function, but its imports don't
      # use its arguments.
      moduleNames = let
        names = prefix: dir: map (file: prefix + lib.removePrefix "${toString dir}/" (toString file));
        homeImports = dir: let home = import dir; in
          (if builtins.isFunction home then home (builtins.mapAttrs (_: _: null) (builtins.functionArgs home)) else home).imports;
      in
        names "" ./modules (import ./modules/default.nix).imports
        ++ names "home/" ./modules/home (homeImports ./modules/home)
        ++ lib.optionals hasOwnModules (names "" ownModules (import ownModules).imports)
        ++ lib.optionals hasOwnHome (names "home/" ownHome (homeImports ownHome));

      # The modules a fresh install starts with (installer/core-modules.nix),
      # and, for a machine, the ones it has that aren't among them: those
      # come with the first deploy, after the first login
      # (installer/first-boot.nix).
      nonCoreModules = builtins.filter (module: !(builtins.elem module coreModules)) moduleNames;
      deferredModules = vars: builtins.filter (module: !(builtins.elem module vars.disabledModules)) nonCoreModules;

      # What a machine is made of: the arguments every module gets
      # (specialArgs) and the list of modules, from its variables (`vars`)
      # and its hardware-configuration.nix (`hardware`). `leftOut` is more
      # modules to leave out, on top of the machine's own disabledModules.
      machineParts = { vars, hardware, leftOut ? [ ], extraModules ? [ ] }: let
        # `inputs` is this repo's, whichever repo the machine is in: what
        # the modules here are written against. A config repo's own
        # modules find its inputs in `configInputs`, and its folder in
        # `configRoot` (where the modules here look for what belongs to
        # the machines: secrets/, hosts/).
        args = { inherit inputs configInputs; configRoot = root; } // removeAttrs vars [ "disabledModules" ];

        # The modules left out, as paths: the files under modules/, the
        # home/ ones from home-manager's module list. A name is looked for
        # here and in the config repo's modules/.
        disabled = home: lib.concatMap (module: [ (./modules + "/${module}") ] ++ lib.optional own (ownModules + "/${module}"))
          (builtins.filter (module: lib.hasPrefix "home/" module == home) (vars.disabledModules ++ leftOut));
      in {
        specialArgs = args;
        modules = [
          # All system modules (see modules/default.nix), minus the ones this
          # machine leaves out. Modules that need another flake's NixOS
          # module (sops-nix, disko, NixVirt, nix-flatpak) import it
          # themselves.
          ./modules
        ] ++ lib.optional hasOwnModules ownModules ++ [
          { disabledModules = disabled false; }
          # The commit the system is built from ("<commit>-dirty" with
          # uncommitted changes; `nixos-version --configuration-revision`
          # shows it): the config repo's. The bar's count of commits not
          # deployed yet starts from it (modules/system/nix.nix). Built
          # from git, as `deploy` and deploy-laptops do; null from a plain
          # folder.
          { system.configurationRevision = configInputs.self.rev or configInputs.self.dirtyRev or null; }
          hardware
        ] ++ lib.optional own {
          # A config repo's machine: the commit of this repo it's built
          # with too, which is where the bar's count of the OS's own
          # commits not deployed yet starts from.
          environment.etc."succubios/os-rev".text = inputs.self.rev or inputs.self.dirtyRev or "";
        } ++ [

          # The user's home-manager config (modules/home), minus the ones this
          # machine leaves out. Two separate definitions, so modules/home stays
          # a top-level module of the user's config rather than an import of
          # one: that keeps the order its packages are merged in.
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.extraSpecialArgs = args;
            home-manager.users.${vars.username} = import ./modules/home;
          }
          { home-manager.users.${vars.username}.disabledModules = disabled true; }
        ] ++ lib.optional hasOwnHome { home-manager.users.${vars.username}.imports = [ ownHome ]; }
        ++ extraModules;
      };

      # A machine in hosts/. Kept apart from mkHost below so the desktop's
      # boot test (tests/desktop-boot.nix) boots exactly these modules in a
      # VM, with only its own overrides on top.
      hostParts = hostname: machineParts {
        vars = hostVars hostname;
        hardware = root + "/hosts/${hostname}/hardware-configuration.nix";
      };

      # The same machine with only the core modules, as a fresh install
      # leaves it: what's missing is listed for it, and its first login
      # starts the deploy that brings it (installer/first-boot.nix). A
      # machine with nothing outside the core is simply itself.
      coreParts = { vars, hardware }: let
        deferred = deferredModules vars;
      in machineParts {
        inherit vars hardware;
        leftOut = deferred;
        extraModules = lib.optional (deferred != [ ]) {
          imports = [ ./installer/first-boot.nix ];
          succubios.deferredModules = deferred;
        };
      };
      coreSystem = parts: (lib.nixosSystem ({ inherit system; } // coreParts parts)).config.system.build.toplevel;

      mkHost = hostname: lib.nixosSystem ({ inherit system; } // hostParts hostname);

      # What a config repo's flake gives out: a system per machine, and
      # each one's core, by name: what fresh-install.sh builds and puts on
      # the disk (`nix build .#coreSystems.<name>`).
      nixosConfigurations = lib.genAttrs hostnames mkHost;
      coreSystems = lib.genAttrs hostnames (hostname: coreSystem {
        vars = hostVars hostname;
        hardware = root + "/hosts/${hostname}/hardware-configuration.nix";
      });
    };

    coreModules = import ./installer/core-modules.nix;

    # This repo's own machines.
    machines = machinesOf { root = ./.; configInputs = inputs; };
    inherit (machines) hostnames hostVars machineParts hostParts nonCoreModules coreSystem;

    # The scripts with tests (tests/scripts.nix), as the desktop's system
    # has them: the deploy commands (system/nix.nix) and the watcher that
    # turns GameMode on for Steam's games (gaming/steam.nix).
    scriptTools = let
      build = inputs.self.nixosConfigurations.hyena.config.system.build;
    in build.deployTools // { inherit (build) steamGamemode succubiSettings; };

    # The install stick's two ISOs (installer/): what both are built from.
    installer = import ./installer {
      inherit inputs lib system hostnames hostVars machineParts nonCoreModules coreSystem;
    };
  in {
    # For a config repo's flake.nix (templates/config has one), whose
    # whole `outputs` can be this:
    #
    #   outputs = inputs: inputs.succubi-os.lib.mkFlake { inherit inputs; root = ./.; };
    #
    # Its machines (nixosConfigurations) and their cores
    # (legacyPackages.x86_64-linux.coreSystems), from its hosts/. A repo
    # with more to give out (a server, packages) merges it in with `//`.
    # machinesOf is the rest of what's known about them, for the same use.
    lib = {
      inherit machinesOf;
      # The flake.lock of a config repo with this flake as its one input,
      # pinned to the state this flake is in (installer/config-lock.nix).
      configLock = import ./installer/config-lock.nix {
        lock = builtins.fromJSON (builtins.readFile ./flake.lock);
        inherit (inputs) self;
      };
      mkFlake = { inputs, root }: let
        its = machinesOf { inherit root; configInputs = inputs; };
      in {
        inherit (its) nixosConfigurations;
        legacyPackages.${system} = { inherit (its) coreSystems; };
      };
    };

    # The skeleton of a config repo (`nix flake init -t github:hellenast/succubi-os`
    # in an empty folder); fresh-install.sh starts a new machine's from it.
    templates.default = {
      path = ./templates/config;
      description = "A config repo: your machines, built with SuccubiOS";
    };

    nixosConfigurations = machines.nixosConfigurations // {
      # The Oracle Cloud server for the self-hosted Beeper bridges and voice
      # transcription (server/, docs/beeper-bridges.md). Its own configuration, not
      # a machine in hosts/: it shares none of their modules.
      hyena-cloud = lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [ ./server ];
      };

      # The Raspberry Pi 3B at home, running Pi-hole (pi/,
      # docs/raspberry-pi.md). Its own configuration too.
      hyena-pi-3b = lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [ ./pi ];
      };
    };

    # Under legacyPackages, which may hold more than packages.
    legacyPackages.${system} = {
      # A machine's core system, by name: what fresh-install.sh builds and
      # puts on the disk (`nix build .#coreSystems.<name>`).
      inherit (machines) coreSystems;

      # The two ISOs' systems themselves, for what's built from one
      # besides the ISO: the install window alone, to try on a desktop
      # (`nix build .#installerSystems.live.config.system.build.installWindow`),
      # and the tests that boot the live session.
      installerSystems = { inherit (installer) live minimal; };

      # The install stick's ISO: this config's own desktop as a live
      # session, to look around in before installing anything, with a
      # window that installs it (installer/live.nix). It holds every
      # machine's core system, so the install needs no internet.
      # prepare-usb.sh builds it with `nix build .#installer-iso` and
      # writes it to the stick.
      #
      # Here and not under packages, which `nix build` looks in first and
      # then here, so the command is the same. What it holds is worked
      # out by building something small while it's evaluated
      # (installer/default.nix's list of build inputs), and
      # `nix flake check --no-build`, which goes through every package,
      # builds nothing: with the ISO among them it failed on any machine
      # that hadn't built that list already, GitHub's included.
      installer-iso = installer.live.config.system.build.isoImage;
    };

    packages.${system} = {
      # The small one, text only: NixOS's minimal installer plus a
      # `fresh-install` command (installer/iso.nix). For a machine with
      # too little RAM to run a desktop from RAM, and it downloads
      # everything it installs (`prepare-usb.sh --minimal`).
      installer-iso-minimal = installer.minimal.config.system.build.isoImage;

      # The Raspberry Pi's SD card image: its whole system (pi/), with SSH
      # on and the keys in, so it's reachable from the first boot
      # (docs/raspberry-pi.md). An ARM build: it needs the emulation from
      # modules/system/nix.nix.
      pi-sd-image = inputs.self.nixosConfigurations.hyena-pi-3b.config.system.build.sdImage;

      # disko's CLI, for fresh-install.sh. Built from here, it uses this
      # flake's nixpkgs (the `follows` in the inputs): the one the machines
      # and the installer ISO are built from, so on that ISO everything it
      # needs is already there. `nix run --inputs-from . disko` would build
      # it from disko's own nixpkgs instead — hundreds of MiB more to
      # download, and a compiler, which a live ISO's RAM can't hold.
      #
      # Its package.nix reads `stdenv.isDarwin`, deprecated in nixpkgs (an
      # evaluation warning every time; upstream still has it). The override
      # hands it the current attribute's answer under the old name — it's
      # only used for that, so the package itself doesn't change.
      disko = inputs.disko.packages.${system}.disko.override {
        stdenv = nixpkgs.legacyPackages.${system}.stdenv // {
          isDarwin = nixpkgs.legacyPackages.${system}.stdenv.hostPlatform.isDarwin;
        };
      };

      # The installer, with the OS it installs: this flake as it is, and
      # the flake.lock a config repo has with it as its one input
      # (installer/config-lock.nix), so the machine is built with this
      # very commit and nothing is asked of GitHub. The install stick's
      # ISOs have it as their `fresh-install` command
      # (installer/common.nix); on any other NixOS installer that's online:
      #   sudo nix --extra-experimental-features 'nix-command flakes' run github:hellenast/succubi-os#fresh-install
      fresh-install = let
        pkgs = nixpkgs.legacyPackages.${system};
        configLock = pkgs.runCommand "config.lock" {
          nativeBuildInputs = [ pkgs.jq ];
          lock = inputs.self.lib.configLock;
          passAsFile = [ "lock" ];
        } "jq . \"$lockPath\" > $out";
      in pkgs.writeShellApplication {
        name = "fresh-install";
        # What the script may not find on an installer that isn't ours:
        # git (the new machine's config is a git repo from the start), jq
        # (--describe and --answers, which the install window uses) and
        # age-keygen (to check an age key without downloading it).
        runtimeInputs = with pkgs; [ util-linux findutils coreutils git jq age ];
        text = ''
          if ((EUID != 0)); then exec sudo "$0" "$@"; fi
          STICK_REPO=${inputs.self.outPath} STICK_LOCK=${configLock} exec bash ${./fresh-install.sh} "$@"
        '';
      };

      # Makes the install stick (prepare-usb.sh), from a machine that has
      # Nix and no copy of the OS:
      #   sudo nix run github:hellenast/succubi-os#prepare-usb -- [OPTIONS] [DEVICE]
      prepare-usb = nixpkgs.legacyPackages.${system}.writeShellApplication {
        name = "prepare-usb";
        runtimeInputs = with nixpkgs.legacyPackages.${system}; [
          util-linux dosfstools rsync curl coreutils diffutils findutils gawk gnused gnugrep xorriso
        ];
        text = ''exec bash ${inputs.self.outPath}/prepare-usb.sh "$@"'';
      };

      # Builds the system of a machine being installed, on this one, and
      # sends it over: for a machine with too little RAM to build its own
      # (installer/build-for.sh; fresh-install.sh says when to run it).
      #   nix run github:hellenast/succubi-os#build-for -- ADDRESS
      build-for = nixpkgs.legacyPackages.${system}.writeShellApplication {
        name = "build-for";
        runtimeInputs = with nixpkgs.legacyPackages.${system}; [ openssh coreutils gnutar gnused gnugrep ];
        text = builtins.readFile ./installer/build-for.sh;
      };

      # The server's voice transcriber, to try it from the desktop
      # (docs/beeper-bridges.md).
      beeper-transcriber = nixpkgs.legacyPackages.${system}.callPackage ./modules/apps/beeper-bridges/pkgs/beeper-transcriber/package.nix { };

      # The scripts' tests (checks.scripts, below) again, with bash tracing
      # what it runs: the result is the report of which of the scripts'
      # lines the tests reach (tests/coverage.sh, docs/deploying.md).
      scripts-coverage = import ./tests/scripts.nix {
        pkgs = nixpkgs.legacyPackages.${system};
        tools = scriptTools;
        coverage = true;
      };

      # The mutation tests of the same scripts: each changed a little, one
      # change at a time, to see whether a test notices (tests/mutate.py).
      # All the mutants here, which takes a while; tests/mutation.sh runs
      # a sample, or the ones on some lines (docs/deploying.md).
      scripts-mutation = lib.makeOverridable (mutation: import ./tests/scripts.nix {
        pkgs = nixpkgs.legacyPackages.${system};
        tools = scriptTools;
        inherit mutation;
      }) { sample = 0; seed = 1; only = ""; jobs = 2; };
    };

    # Tests, run on GitHub for every push, pull request and flake input
    # bump (.github/workflows/check.yml), or here with
    # `nix build .#checks.x86_64-linux.<name> -L` (docs/deploying.md).
    checks.${system} = {
      # The desktop, booted in a VM, all the way to the caelestia shell on
      # screen, with no failed units (tests/desktop-boot.nix).
      desktop-boot = import ./tests/desktop-boot.nix {
        pkgs = nixpkgs.legacyPackages.${system};
        host = hostParts "hyena";
      };

      # A new machine's first deploy, started by the step that finishes
      # an install, gets to its end though it removes that step
      # (tests/first-boot.nix).
      first-boot = import ./tests/first-boot.nix { pkgs = nixpkgs.legacyPackages.${system}; };

      # The links Millennium is loaded through, made in a stand-in for
      # Steam's folder (tests/millennium-links.nix).
      millennium-links = import ./tests/millennium-links.nix { pkgs = nixpkgs.legacyPackages.${system}; };

      # The installer's functions and the deploy scripts, each against
      # stand-ins for what it would change (tests/scripts.nix).
      scripts = import ./tests/scripts.nix {
        pkgs = nixpkgs.legacyPackages.${system};
        tools = scriptTools;
      };

      # The .nix files, read by two linters (tests/lint.nix): arguments
      # and bindings nothing uses, and code Nix has a plainer way to
      # write.
      lint = import ./tests/lint.nix { pkgs = nixpkgs.legacyPackages.${system}; };
    };
  };
}
