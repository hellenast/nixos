{ pkgs, options, username, ... }:

# Development tooling: language version managers, Docker, a local Rancher
# server, Kubernetes/cloud CLIs, and testing/API/DB tools. Nothing here
# runs until it's used.
let
  # `prisma-engines [folder]`: Prisma (up to 6; 7 has no native engines)
  # asks for "linux-nixos" engines, which Prisma doesn't build, so
  # `prisma generate` (often a project's postinstall) fails here. The
  # Debian OpenSSL 3 builds run fine through nix-ld. This fetches them for
  # the engine version the project pins, checks their sha256, and points
  # ~/.cache/prisma-engines/current at them; PRISMA_QUERY_ENGINE_LIBRARY
  # and PRISMA_SCHEMA_ENGINE_BINARY (below) point there. Run it in the
  # project before its first install, and again after a Prisma upgrade.
  # `current` is one per user: two projects on different Prisma versions
  # need it run again when switching between them.
  prismaEngines = pkgs.writeShellApplication {
    name = "prisma-engines";
    runtimeInputs = with pkgs; [ coreutils curl gzip jq git ];
    text = ''
      top="''${1:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
      pkg="$top/node_modules/@prisma/engines-version/package.json"
      lock="$top/package-lock.json"
      commit=""
      if [ -f "$pkg" ]; then
        commit="$(jq -r '.prisma.enginesVersion // empty' "$pkg")"
      elif [ -f "$lock" ]; then
        # Before the first install: the version npm's lockfile pins.
        version="$(jq -r '.packages["node_modules/@prisma/engines-version"].version // empty' "$lock")"
        commit="''${version##*.}"
      fi
      if ! [[ "$commit" =~ ^[0-9a-f]{40}$ ]]; then
        echo "prisma-engines: no Prisma engine version found in $top" >&2
        echo "(no node_modules/@prisma/engines-version, nor one in package-lock.json)." >&2
        exit 1
      fi

      target=debian-openssl-3.0.x
      cache="$HOME/.cache/prisma-engines"
      dir="$cache/$commit"
      base="https://binaries.prisma.sh/all_commits/$commit/$target"
      mkdir -p "$dir"

      # fetch <file> <mode>: downloads, checks the sha256 Prisma publishes
      # next to it, and only then puts it in place.
      fetch() {
        local out="$dir/$1" tmp want got
        [ -s "$out" ] && return 0
        tmp="$(mktemp "$dir/.$1.XXXXXX")"
        curl -fsSL "$base/$1.gz" | gunzip > "$tmp"
        want="$(curl -fsSL "$base/$1.sha256" | cut -d' ' -f1)"
        got="$(sha256sum "$tmp" | cut -d' ' -f1)"
        if [ "$want" != "$got" ]; then
          rm -f "$tmp"
          echo "prisma-engines: checksum mismatch for $1" >&2
          exit 1
        fi
        chmod "$2" "$tmp"
        mv "$tmp" "$out"
      }
      fetch libquery_engine.so.node 0644
      fetch schema-engine 0755

      ln -sfn "$commit" "$cache/current"
      echo "Prisma engines $commit ($target) in $cache/current"
    '';
  };
in
{
  # --- Languages: version managers, not fixed versions ---
  # Each project picks its own versions, so none are installed from
  # nixpkgs. mise installs and switches Node, Python, Go, Bun, pnpm,
  # Java, .NET, ... per project: from a project's mise.toml, or from the
  # version files other managers use (.nvmrc, .node-version,
  # .python-version, ...; enabled below). rustup does the same for Rust,
  # from rust-toolchain.toml.
  #
  # What they download are prebuilt, dynamically linked binaries, which
  # run through nix-ld (system/nix.nix). rustup is nixpkgs' build, which
  # patches the toolchains it downloads for NixOS itself.
  #
  # mise's shims (one small script per tool, picking the version for the
  # current folder) go first on the session's PATH, so the versions apply
  # in every shell and in apps started from the launcher (VSCodium) alike,
  # with no shell hook. cargo install puts its binaries in ~/.cargo/bin.
  environment.sessionVariables.PATH = [
    "$HOME/.local/share/mise/shims"
    "$HOME/.cargo/bin"
  ];

  # mise's system-wide config: defaults, used where a project sets nothing.
  # `mise use -g <tool>@<version>` writes ~/.config/mise/config.toml, which
  # overrides this; a project's own config overrides both. The home-manager
  # half below installs these.
  environment.etc."mise/config.toml".text = ''
    [tools]
    node = "lts"
    python = "3"
    bun = "latest"
    pnpm = "latest"

    [settings]
    # Prebuilt Node and Python, never built from source. mise's default on
    # NixOS is still to compile them (it doesn't look for nix-ld), which
    # fails without a build environment and would take most of an hour
    # with one.
    all_compile = false
    # Read other version managers' files too (nvm, nodenv, pyenv, ...).
    idiomatic_version_file_enable_tools = ["node", "python", "go", "ruby", "java", "bun"]
  '';

  # --- Docker ---
  virtualisation.docker.enable = true;
  # dockerd isn't started at boot. docker.socket starts it on demand the
  # first time any `docker` command runs, so it costs nothing while idle.
  virtualisation.docker.enableOnBoot = false;
  # Run `docker` without sudo (applies after logging out and back in).
  users.users.${username}.extraGroups = [ "docker" ];

  # A published port (`-p 3000:3000`, `ports:` in a compose file) listens
  # on this machine only, not on every network it's connected to. Docker
  # forwards published ports to the container before the NixOS firewall
  # sees them, so without this the firewall doesn't protect them: a dev
  # server or database in a container was reachable from a café's Wi-Fi,
  # and over Tailscale. To show one to another device on purpose, publish
  # it on all addresses explicitly: `-p 0.0.0.0:3000:3000`.
  virtualisation.docker.daemon.settings.ip = "127.0.0.1";

  # --- Rancher server (web GUI) ---
  # Rancher's GUI is this web dashboard, run as a container (Rancher Desktop
  # is a different, unpackaged app). It bundles its own k3s cluster for its
  # management components, so there's no separate `services.k3s` — clusters
  # are created/imported and managed from here or the `rancher` CLI.
  #
  # --privileged is required for the embedded k3s. State (users, clusters)
  # persists in the "rancher-data" volume. Host ports 8080/8443 leave 80/443
  # free, on 127.0.0.1 only: it's an admin panel for a privileged
  # container, and Docker's ports bypass the firewall (above). Only runs
  # when started by hand:
  #   systemctl start docker-rancher   # https://localhost:8443
  #   systemctl stop docker-rancher
  #
  # A fixed version rather than `latest`, so an update is a decision and
  # not whatever was pushed last. Rancher upgrades its data in place and
  # won't run on data a newer version wrote, so this only ever goes up:
  # check the release notes (github.com/rancher/rancher/releases), and that
  # Docker Hub has the tag (some releases are Rancher Prime only).
  virtualisation.oci-containers.backend = "docker";
  virtualisation.oci-containers.containers.rancher = {
    image = "rancher/rancher:v2.16.0";
    ports = [ "127.0.0.1:8080:80" "127.0.0.1:8443:443" ];
    volumes = [ "rancher-data:/var/lib/rancher" ];
    extraOptions = [ "--privileged" ];
    autoStart = false;
  };

  environment.systemPackages = with pkgs; [
    mise    # version manager for most languages (above)
    rustup  # Rust toolchains (above)

    # Native builds: node-gyp addons without a prebuilt binary, Rust crates
    # with C parts (cc is also Rust's linker), Python wheels built from
    # source.
    gcc
    gnumake
    # `openssl version` is how Prisma picks which build of its engines to
    # download; without it, it guesses OpenSSL 1.1, which isn't there.
    openssl
    prismaEngines  # Prisma's engines for a project (above)

    docker-compose   # multi-container compose files (docker-compose.yml)
    docker-buildx    # buildx plugin, for multi-arch/advanced image builds

    # Docker registry logins kept encrypted in pass instead of in plain text
    # in ~/.docker/config.json: `{"credsStore": "pass"}` there. pass needs a
    # GPG key (docs/manual-setup.md); gpg-agent is set up below.
    pass
    docker-credential-helpers  # docker-credential-pass

    # --- Kubernetes and cloud ---
    kubectl          # Kubernetes API client (Rancher's clusters or remote ones)
    kubernetes-helm  # Kubernetes package manager (charts)
    rancher          # CLI for the Rancher server above, or remote ones
    kubelogin        # Azure (AKS) sign-in for kubectl
    tilt             # dev loop: rebuilds and redeploys to a cluster on every change
    azure-cli        # `az`
    gettext          # envsubst, for templated manifests

    # --- Code hosting and analysis ---
    gh                 # GitHub CLI (also git's HTTPS credentials for GitHub, below)
    sonar-scanner-cli  # SonarQube/SonarCloud analysis from a local checkout

    # nixpkgs' Cypress bundles its patched Electron and every library it
    # needs, so `cypress open`/`cypress run` work with no extra setup.
    cypress  # E2E testing framework

    # --- Databases ---
    # Databases themselves run per project from docker-compose (or are
    # remote), so there's no `services.postgresql` or `services.mongodb`.
    beekeeper-studio  # GUI DB client (Postgres/MySQL/SQLite/...)
    mongodb-compass   # GUI MongoDB client (Beekeeper's MongoDB support is paid)
    mongosh           # MongoDB shell
    mongodb-tools     # mongodump/mongorestore/mongoexport/mongoimport

    insomnia  # GUI API client (REST/GraphQL/gRPC)
  ];

  # nixpkgs marks Cypress insecure: it bundles an Electron that's past
  # its end of life (15.19.0: Electron 37, EOL since October 2025, with
  # known CVEs; 16.2.1: Electron 41, EOL since August 2026). Accepted for
  # a test runner pointed at my own apps. Pinned to the exact version on
  # purpose: when nixpkgs bumps Cypress the exception stops matching, and
  # if the new one is still flagged the build fails again, so the call
  # gets made again.
  #
  # Two versions while the flake input bump that brings 16.2.1 is open:
  # main has to build both with the nixpkgs it has and with the bump's.
  # Once that's merged, 15.19.0 can go.
  nixpkgs.config.permittedInsecurePackages = [ "cypress-15.19.0" "cypress-16.2.1" ];

  # --- Browsers and runtimes that npm and friends download ---
  # Two of them look at /etc/os-release, see "nixos", and give up before
  # downloading anything, though their Debian/Ubuntu builds run here:
  #  - mongodb-memory-server (a project's tests' in-memory MongoDB) has no
  #    NixOS build to pick; told to take Ubuntu 22.04's.
  #  - Prisma's engines: `prisma-engines` (above) fetches them, and these
  #    point Prisma at what it fetched.
  environment.sessionVariables.MONGOMS_DISTRO = "ubuntu-22.04";
  environment.sessionVariables.PRISMA_QUERY_ENGINE_LIBRARY = "$HOME/.cache/prisma-engines/current/libquery_engine.so.node";
  environment.sessionVariables.PRISMA_SCHEMA_ENGINE_BINARY = "$HOME/.cache/prisma-engines/current/schema-engine";

  # nix-ld's default libraries (system/nix.nix) cover most prebuilt binaries
  # (Biome, esbuild, sharp, Prisma's engines, mongodb-memory-server's
  # MongoDB, ...). Not the browsers Playwright (`npx playwright install
  # chromium firefox`) and Puppeteer download, or .NET (ICU). These are
  # what those link against. Listing the option's default here too keeps
  # it: a definition replaces the default instead of adding to it.
  #
  # Playwright's WebKit needs more than this (GStreamer, WPE); run WebKit
  # tests in Microsoft's Playwright image instead (docs/manual-setup.md).
  programs.nix-ld.libraries = options.programs.nix-ld.libraries.default ++ (with pkgs; [
    glib nss nspr dbus atk at-spi2-atk at-spi2-core cups libdrm expat
    libxkbcommon mesa libgbm alsa-lib pango cairo gtk3 fontconfig freetype
    libx11 libxcomposite libxdamage libxext libxfixes libxrandr libxcb
    libxshmfence libxcursor libxi libxrender libxtst libxscrnsaver
    icu
  ]);

  # --- The user's half ---
  # A function, for home-manager's own lib (lib.hm, below).
  home-manager.users.${username} = { lib, ... }: {
    # Installs mise's defaults (/etc/mise/config.toml, above) and any tool
    # in ~/.config/mise/config.toml that's missing, and gives rustup a
    # default toolchain if it has none. Needs the network; without it,
    # it's skipped and tried again on the next activation. Project versions
    # are installed on first use in the project (`mise install` there).
    #
    # Whether there's a network is asked first, and for a few seconds at
    # most. Left to find out by themselves, mise and rustup kept retrying
    # for three and a half minutes with something missing and no
    # connection (a first boot before the Wi-Fi is up, the boot test's
    # VM), and the activation was then killed at its five-minute limit
    # with the steps after this one not done.
    home.activation.devToolchains = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      export PATH="${lib.makeBinPath [ pkgs.mise pkgs.rustup pkgs.coreutils pkgs.gnutar pkgs.gzip pkgs.xz pkgs.curl pkgs.gnupg ]}:$PATH"
      if curl --silent --fail --head --connect-timeout 5 --max-time 8 --output /dev/null https://github.com; then
        $DRY_RUN_CMD mise install --yes --quiet || true
        if ! rustup default >/dev/null 2>&1; then
          $DRY_RUN_CMD rustup default stable || true
        fi
      else
        echo "No connection: the dev toolchains (mise, rustup) are left for the next activation."
      fi
    '';

    # In interactive fish, mise also loads a project's [env] section (its
    # environment variables) on entering the folder, which the shims alone
    # don't. The dots' fish config (home/terminal.nix) is linked file by
    # file, so this sits next to it; fish reads conf.d before config.fish.
    xdg.configFile."fish/conf.d/mise.fish".text = ''
      if status is-interactive
          mise activate fish | source
      end
    '';

    # pass needs a GPG key; gpg-agent asks for its passphrase in a Qt
    # dialog, which works under Hyprland without a GNOME keyring.
    programs.gpg.enable = true;
    services.gpg-agent = {
      enable = true;
      pinentry.package = pkgs.pinentry-qt;
    };

    # git over HTTPS to GitHub signs in through gh, with GH_TOKEN from the
    # secrets (docs/secrets.md). It's what `gh auth setup-git` writes, but
    # that writes gh's store path into ~/.gitconfig, which stops working
    # once an update replaces gh and the old path is garbage-collected.
    # The empty helper first drops any other helper for these hosts.
    programs.git = {
      enable = true;
      settings.credential = {
        "https://github.com".helper = [ "" "!${pkgs.gh}/bin/gh auth git-credential" ];
        "https://gist.github.com".helper = [ "" "!${pkgs.gh}/bin/gh auth git-credential" ];
      };
    };

    # Global gitignore: Claude Code's per-user project settings and direnv's
    # cache (home/terminal.nix) never belong in a repo.
    xdg.configFile."git/ignore".text = ''
      **/.claude/settings.local.json
      .direnv/
    '';
  };
}
