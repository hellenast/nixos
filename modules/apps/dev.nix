{ pkgs, options, username, ... }:

# Development tooling: language version managers, Docker, a local Rancher
# server, Kubernetes/cloud CLIs, and testing/API/DB tools. Nothing here
# runs until it's used.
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

  # --- Rancher server (web GUI) ---
  # Rancher's GUI is this web dashboard, run as a container (Rancher Desktop
  # is a different, unpackaged app). It bundles its own k3s cluster for its
  # management components, so there's no separate `services.k3s` — clusters
  # are created/imported and managed from here or the `rancher` CLI.
  #
  # --privileged is required for the embedded k3s. State (users, clusters)
  # persists in the "rancher-data" volume. Host ports 8080/8443 leave 80/443
  # free. Only runs when started by hand:
  #   systemctl start docker-rancher   # https://localhost:8443
  #   systemctl stop docker-rancher
  virtualisation.oci-containers.backend = "docker";
  virtualisation.oci-containers.containers.rancher = {
    image = "rancher/rancher:latest";
    ports = [ "8080:80" "8443:443" ];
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
    gh                 # GitHub CLI (also git's HTTPS credentials: `gh auth setup-git`)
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

  # nixpkgs marks Cypress insecure: it bundles Electron 37, EOL since
  # October 2025, with known CVEs. Accepted for a test runner pointed at my
  # own apps. Pinned to the exact version on purpose: when nixpkgs bumps
  # Cypress the exception stops matching, and if the new one is still
  # flagged the build fails again, so the call gets made again.
  nixpkgs.config.permittedInsecurePackages = [ "cypress-15.19.0" ];

  # --- Browsers and runtimes that npm and friends download ---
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
    home.activation.devToolchains = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      export PATH="${lib.makeBinPath [ pkgs.mise pkgs.rustup pkgs.coreutils pkgs.gnutar pkgs.gzip pkgs.xz pkgs.curl pkgs.gnupg ]}:$PATH"
      $DRY_RUN_CMD mise install --yes --quiet || true
      if ! rustup default >/dev/null 2>&1; then
        $DRY_RUN_CMD rustup default stable || true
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

    # Global gitignore: Claude Code's per-user project settings and direnv's
    # cache (home/terminal.nix) never belong in a repo.
    xdg.configFile."git/ignore".text = ''
      **/.claude/settings.local.json
      .direnv/
    '';
  };
}
