{ pkgs, host }:

# The desktop's boot test: the hyena configuration, booted in a VM, has to
# get all the way to the caelestia shell on screen, with no failed systemd
# units on the way. A flake input bump (nixpkgs, Hyprland, caelestia, ...)
# can build fine and still leave the desktop at a black screen: a service
# that no longer starts, Hyprland refusing the config, the shell crashing
# at startup. This catches those before the bump is merged, instead of on
# the next `deploy`.
#
#   nix build ~/succubi-os#checks.x86_64-linux.desktop-boot -L
#
# runs it here (docs/deploying.md). The screenshots it takes end up in
# ./result.
#
# `host` is the desktop's specialArgs and module list from flake.nix
# (hostParts), so the VM boots the very modules `deploy` builds the
# desktop from. The overrides below only swap out what a VM can't have:
# the real disk, the GPU, the boot splash, and the age key the secrets
# are encrypted for.
pkgs.testers.runNixOSTest {
  name = "desktop-boot";

  node.specialArgs = host.specialArgs;
  # The desktop's modules set nixpkgs options of their own (unfree
  # packages, overlays). By default a test hands every machine one shared,
  # read-only nixpkgs, which would refuse them; this gives the VM its own,
  # set up by its config as on the real machine.
  node.pkgsReadOnly = false;

  nodes.machine = { config, lib, ... }: {
    imports = host.modules;

    # --- The VM itself ---
    # The desktop has 32 GB and loads a lot at login (Hyprland, the shell,
    # the user's services). A GitHub runner has 16 GB and 4 cores.
    virtualisation.memorySize = 6144;
    virtualisation.cores = 4;
    # The root disk is a fresh, sparse image every run: only what the boot
    # writes takes up room. The Nix store comes from the host.
    virtualisation.diskSize = 8192;

    # A display Hyprland can run on. QEMU's default card (-vga std) has no
    # DRM device for a Wayland compositor to drive; virtio-gpu has one. With
    # no 3D on the host (a CI runner has no GPU), Mesa renders in software
    # (llvmpipe), which is enough for Hyprland and the shell. nixpkgs' own
    # Sway test does the same.
    virtualisation.qemu.options = [ "-vga none" "-device virtio-gpu-pci,xres=1920,yres=1080" ];

    # No internet, wherever the test runs. Inside `nix build` the sandbox
    # already cuts it off, but GitHub runs the test's driver directly
    # (check.yml), where QEMU would otherwise hand the VM the runner's
    # connection. The same boot either way, and one that doesn't depend on
    # what's up on the internet that day.
    virtualisation.restrictNetwork = true;

    # /home is snapshotted hourly on the real machine (system/snapshots.nix),
    # where it's a btrfs subvolume. The VM's isn't, so a snapshot or the
    # cleanup would fail, and only in a run that crosses the hour or lasts
    # past ten minutes: a test that fails now and then for nothing.
    systemd.timers.snapper-timeline.enable = false;
    systemd.timers.snapper-cleanup.enable = false;

    # --- Disk ---
    # disko describes the real disk: LUKS on the NVMe, btrfs subvolumes, a
    # swapfile (system/disko.nix). None of it exists in the VM, which
    # mounts its own image and the host's store instead. This drops
    # everything disko adds to the config (fileSystems, swap, the LUKS
    # device the initrd would wait for).
    disko.enableConfig = false;

    # --- Boot splash ---
    # Plymouth only draws the splash and the LUKS prompt (system/boot.nix),
    # and the VM has no LUKS. Left on, it holds the display until it quits,
    # which in a VM with no real GPU can race greetd for the console.
    boot.plymouth.enable = lib.mkForce false;

    # --- Secrets ---
    # The sops secrets (secrets/*.yaml) are encrypted for the desktop's
    # own age key, which never leaves the machine, so here they can't be
    # decrypted. Rather than leave out the modules that need them
    # (ProtonVPN, ai-memory, the home network check), which would test a
    # different desktop, every secret is stubbed: tests/secrets/secrets.yaml
    # has made-up values under the same names, encrypted for a key made for
    # this test, tests/secrets/test-age-key.txt. That key is public on
    # purpose and protects nothing. So sops-nix decrypts at boot as on the
    # real machine, and the services that read the secrets start as they
    # would there (the made-up WireGuard tunnel comes up; it just never
    # reaches anything).
    #
    # The key goes where the real one lives (sops.age.keyFile,
    # /var/lib/sops-nix/key.txt), copied there just before sops-nix's own
    # activation step decrypts: sops-nix refuses a key file in the Nix
    # store, which anyone can read.
    system.activationScripts.bootTestAgeKey = ''
      install -D -m 0400 ${./secrets/test-age-key.txt} ${config.sops.age.keyFile}
    '';
    system.activationScripts.setupSecrets.deps = [ "bootTestAgeKey" ];
    sops.defaultSopsFile = lib.mkForce ./secrets/secrets.yaml;
    sops.secrets = lib.genAttrs [ "protonvpn-conf" "ai-memory-token" "ai-memory-env" ]
      (_: { sopsFile = lib.mkForce ./secrets/secrets.yaml; });

    # A secret added to a module later, without a stub here, would point at
    # the real file and fail to decrypt in the VM. This says so at build
    # time, with what to do, instead of as a failed unit.
    assertions = [{
      assertion = lib.all (secret: secret.sopsFile == ./secrets/secrets.yaml) (lib.attrValues config.sops.secrets);
      message = ''
        The boot test (tests/desktop-boot.nix) has no stub for the sops secret(s)
        ${toString (lib.attrNames (lib.filterAttrs (_: secret: secret.sopsFile != ./secrets/secrets.yaml) config.sops.secrets))}.
        Add each one to sops.secrets there and to tests/secrets/secrets.yaml (see the comment there).
      '';
    }];
  };

  testScript = { nodes, ... }: let
    user = host.specialArgs.username;
    gvfs = nodes.machine.services.gvfs.package;
    # An AppImage to run: appimagetool, the one nixpkgs tests appimage-run
    # with. A command-line program, so what it prints tells that it ran.
    sampleAppImage = pkgs.fetchurl {
      url = "https://github.com/AppImage/AppImageKit/releases/download/12/appimagetool-x86_64.AppImage";
      sha256 = "04ws94q71bwskmhizhwmaf41ma4wabvfgjgkagr8wf3vakgv866r";
    };
  in ''
    # Units that can't work in a VM, and why. Anything else that fails, at
    # boot or in the user's session ("user:<unit>"), fails the test.
    allowed_failures = {
        "smartd.service":
            "smartd watches the disk's SMART health, and the VM's virtual disk has none: "
            "it exits saying there's nothing to monitor (system/disk-health.nix).",
        "nixvirt.service":
            "The Windows VM's definition passes the macro pad's USB receiver through to it "
            "(virtualisation/windows-vm.nix), and libvirt refuses a device that isn't plugged in.",
        "flatpak-managed-install.service":
            "Installs the system Flatpaks from Flathub (desktop/flatpak.nix), and the VM has no internet.",
    }

    def failed_units(user_units: bool) -> set[str]:
        command = "systemctl list-units --failed --plain --no-legend"
        if user_units:
            command = "systemctl --user --machine=${user}@ list-units --failed --plain --no-legend"
        out = machine.succeed(command)
        return {line.split()[0] for line in out.splitlines() if line.strip()}

    def check_no_failed_units():
        failed = failed_units(False) | {f"user:{unit}" for unit in failed_units(True)}
        # Each failed unit's last log lines, to see why without rerunning.
        for unit in sorted(failed):
            if unit.startswith("user:"):
                machine.execute(f"journalctl --no-pager -b -n 40 _UID=$(id -u ${user}) --user-unit {unit.removeprefix('user:')} >&2")
            else:
                machine.execute(f"journalctl --no-pager -b -n 40 -u {unit} >&2")
        unexpected = sorted(failed - allowed_failures.keys())
        assert not unexpected, f"failed units: {unexpected}"

    def hyprctl(command: str) -> str:
        # As the user, for the first (only) Hyprland instance.
        return f"su ${user} -c 'XDG_RUNTIME_DIR=/run/user/$(id -u ${user}) hyprctl -i 0 {command}'"

    machine.start()

    try:
        with subtest("the system boots to the graphical target"):
            machine.wait_for_unit("multi-user.target")
            machine.wait_for_unit("graphical.target")

        with subtest("greetd logs the user in and starts Hyprland"):
            machine.wait_for_unit("greetd.service")
            # Hyprland's binary is wrapped: its process is .Hyprland-wrapped,
            # cut to 15 characters.
            machine.wait_until_succeeds("pgrep -u ${user} -x '\\.?Hyprland(-wrapp)?'", timeout=180)
            # It answers on its socket: up, with the config loaded.
            machine.wait_until_succeeds(hyprctl("version"), timeout=120)

        with subtest("the caelestia shell starts, and stays up"):
            # The dots' execs.lua runs `caelestia shell -d`, which starts
            # quickshell with the shell's config.
            machine.wait_until_succeeds("pgrep -u ${user} -f quickshell", timeout=180)
            # And it's on screen: its bar and panels are layer surfaces,
            # each named caelestia-<something>.
            machine.wait_until_succeeds(f"{hyprctl('layers')} | grep -q caelestia", timeout=120)
            first = machine.succeed("pgrep -u ${user} -f quickshell | sort").split()
            # Crashes tend to come a few seconds in: a QML error once the
            # services it talks to answer, or a crash drawing the first
            # frame. The same processes a minute later means it stayed up.
            machine.sleep(60)
            second = machine.succeed("pgrep -u ${user} -f quickshell | sort").split()
            assert first == second, f"quickshell restarted or exited: {first} -> {second}"
            machine.screenshot("desktop")

        with subtest("no failed units"):
            # Let the boot and the login settle first: a unit still
            # starting could fail right after the check otherwise.
            machine.wait_until_succeeds("systemctl list-jobs --no-legend | wc -l | grep -qx 0", timeout=300)
            check_no_failed_units()

        with subtest("the shell's transparency is off in game mode"):
            # The shell's transparency (Wallpaper & style) is drawn over
            # blur, which game mode turns off: left on, the bar and the
            # panels showed what's behind them through their text. A
            # pixel of the bar's edge tells: its own colour when opaque,
            # mixed with what's behind when not.
            def as_user(command: str) -> str:
                # In sh: the user's own shell is fish.
                return (f"su ${user} -s /bin/sh -c 'export XDG_RUNTIME_DIR=/run/user/$(id -u ${user}); "
                        f"export PATH=/etc/profiles/per-user/${user}/bin:$PATH; "
                        f"export WAYLAND_DISPLAY=$(basename $(ls $XDG_RUNTIME_DIR/wayland-* | grep -v lock | head -n 1)); {command}'")

            def bar_pixel() -> str:
                return machine.succeed(as_user('${pkgs.grim}/bin/grim -g "2,700 1x1" -t ppm - | tail -c 3 | od -An -tx1')).strip()

            def wait_for_bar_pixel(expected: str, same: bool):
                def check(_) -> bool:
                    return (bar_pixel() == expected) == same
                with machine.nested(f"waiting for the bar's pixel to {'be' if same else 'differ from'} {expected}"):
                    retry(check, timeout_seconds=60)

            def set_transparency(enabled: str):
                machine.succeed(as_user(
                    f"f=$HOME/.config/caelestia/shell.json; ${pkgs.jq}/bin/jq \".appearance.transparency.enabled = {enabled}\" $f > $f.new && mv $f.new $f"))

            opaque = bar_pixel()
            set_transparency("true")
            wait_for_bar_pixel(opaque, same=False)
            machine.screenshot("transparent")

            machine.succeed(as_user("caelestia shell gameMode enable"))
            wait_for_bar_pixel(opaque, same=True)
            machine.screenshot("game-mode")

            # And back with game mode off: the setting was left alone.
            machine.succeed(as_user("caelestia shell gameMode disable"))
            wait_for_bar_pixel(opaque, same=False)

        with subtest("a gvfs started outside the session can't mount on ~/.gvfs"):
            # A program run with a cleared environment gets a private D-Bus
            # and its own gvfs, without $XDG_RUNTIME_DIR, which mounts on
            # ~/.gvfs. Its mount, left dead when it went, made GTK's file
            # pickers fail on the home folder (desktop/thunar.nix). Started
            # here the same way, it has to find ~/.gvfs read-only and root's.
            home = machine.succeed("getent passwd ${user} | cut -d: -f6").strip()
            assert machine.succeed(f"stat -c %U:%a {home}/.gvfs").strip() == "root:555"
            machine.succeed(
                f"su ${user} -s /bin/sh -c 'env -i HOME={home} PATH=/run/current-system/sw/bin "
                "dbus-run-session -- sh -c \"${gvfs}/libexec/gvfsd & sleep 5; "
                f"findmnt {home}/.gvfs > /tmp/gvfs-mount; kill \\$!\"'"
            )
            mounted = machine.succeed("cat /tmp/gvfs-mount").strip()
            assert not mounted, f"the stray gvfs mounted on ~/.gvfs: {mounted}"
            # And the home folder lists, as a file picker would.
            machine.succeed(f"su ${user} -s /bin/sh -c 'ls -a {home} > /dev/null'")

        with subtest("an AppImage runs, marked as a program or not"):
            # NixOS can't start an AppImage as it is, so a double click
            # in Thunar did nothing (desktop/appimage.nix).
            #
            # Saved as a browser saves it, not marked as a program: a
            # double click opens it with its type's default app, as `gio
            # open` does here. That app has to be appimage-run, which
            # unpacks the AppImage under ~/.cache before it runs it.
            appimage = f"{home}/Sample.AppImage"
            machine.succeed(f"install -o ${user} -m 644 ${sampleAppImage} {appimage}")
            for mime in ["application/vnd.appimage", "application/x-iso9660-appimage"]:
                default = machine.succeed(as_user(f"${pkgs.xdg-utils}/bin/xdg-mime query default {mime}")).strip()
                assert default == "appimage-run.desktop", f"{mime} opens with {default}"
            machine.succeed(as_user(f"${pkgs.glib}/bin/gio open {appimage}"))
            machine.wait_until_succeeds(f"test -x {home}/.cache/appimage-run/*/AppRun", timeout=60)

            # Marked as a program: Thunar starts it as one, and the kernel
            # has to hand it to appimage-run (binfmt_misc).
            machine.succeed(f"chmod +x {appimage}")
            version = machine.succeed(as_user(f"{appimage} --version 2>&1"))
            assert "appimagetool" in version, f"the AppImage printed: {version}"
    except Exception:
        # Where it stopped, for the run's artifacts (check.yml).
        machine.screenshot("failure")
        raise
  '';
}
