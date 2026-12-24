{ pkgs }:

# The step that finishes an install (installer/first-boot.nix), in a small
# VM: a little after the first login it starts the machine's first deploy,
# and that deploy has to get to its end.
#
# What ends it is a switch to the whole system, which no longer has the
# step: systemd stops the step's service there, and whatever that service
# started along with it. Started from inside it, the deploy was killed at
# that point every time, the switch half done and the bar left saying
# "deploying" — found on the first machine installed this way. So the step
# hands the deploy to a unit of its own, and this checks that it outlives
# the step's.
#
#   nix build ~/succubi-os#checks.x86_64-linux.first-boot -L
#
# Nothing is built or downloaded in the VM: `deploy-from-bar` is a
# stand-in that does what the real one's switch does to the step (stops
# its units), and then says it got past that.
let
  username = "tester";

  deployFromBar = pkgs.writeShellScriptBin "deploy-from-bar" ''
    echo "$*" > "$HOME/deploy-started"
    sleep 2
    # The switch to the whole system: its units replace these.
    ${pkgs.systemd}/bin/systemctl --user stop succubi-finish-setup.timer succubi-finish-setup.service
    sleep 2
    echo done > "$HOME/deploy-done"
  '';
in
pkgs.testers.runNixOSTest {
  name = "first-boot";

  node.specialArgs = { inherit username; };

  nodes.machine = {
    imports = [ ../installer/first-boot.nix ];

    succubios.deferredModules = [ "gaming/steam.nix" "desktop/disks.nix" ];
    # No network in here; any file says "online".
    succubios.setupOnlineCheck = "file:///etc/hostname";
    # modules/system/nix.nix's, on a real machine.
    system.build.deployTools = { inherit deployFromBar; };
    security.polkit.enable = true;
    security.polkit.enablePkexecWrapper = true;

    users.users.${username} = {
      isNormalUser = true;
      uid = 1000;
      # Its systemd, and so the step's timer, without a login.
      linger = true;
    };
  };

  testScript = ''
    user = "sudo -u ${username} XDG_RUNTIME_DIR=/run/user/1000"
    home = "/home/${username}"

    machine.wait_for_unit("user@1000.service")

    with subtest("the step is waiting, with the modules still to come"):
        machine.succeed("grep -qx gaming/steam.nix /etc/succubios/setup-pending")
        machine.succeed(f"{user} systemctl --user is-active succubi-finish-setup.timer")

    with subtest("it starts the first deploy"):
        machine.succeed(f"{user} systemctl --user start succubi-finish-setup.service")
        machine.wait_for_file(f"{home}/deploy-started")
        machine.succeed(f"grep -qx -- --setup {home}/deploy-started")

    with subtest("the deploy outlives the step it replaces"):
        machine.wait_for_file(f"{home}/deploy-done")
        # And it did stop the step's units on the way, as a switch does.
        machine.fail(f"{user} systemctl --user is-active succubi-finish-setup.timer")

    with subtest("a deploy that worked leaves no count of tries behind"):
        machine.wait_until_succeeds(f"test ! -e {home}/.local/state/succubi-updates/setup-tries")
  '';
}
