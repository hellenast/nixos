{ config, lib, pkgs, username, ... }:

# What a freshly installed machine has that it loses again: the step that
# finishes the install. fresh-install.sh puts only the core on the disk
# (core-modules.nix), from the stick; a machine with more modules than
# that gets this one too (flake.nix's coreParts), and it brings the rest:
# a little after the first login, once the machine is online, it runs
# `deploy`, which builds the whole machine as hosts/<name> describes it,
# downloading what's missing. The desktop works meanwhile, and the bar's
# update icon shows it happening.
#
# The system that deploy switches to is the machine's real one, which
# doesn't have this module: the step, its timer and its polkit rule are
# gone with it.
let
  deferred = config.succubios.deferredModules;
  stateDir = "\${XDG_STATE_HOME:-$HOME/.local/state}/succubi-updates";

  # The deploy itself, and what's said or tidied when it ends. Apart from
  # the step below that starts it, because it runs as a unit of its own
  # (see there).
  firstDeploy = pkgs.writeShellApplication {
    name = "succubi-first-deploy";
    runtimeInputs = [ config.system.build.deployTools.deployFromBar pkgs.libnotify pkgs.coreutils ];
    text = ''
      state="${stateDir}"
      if deploy-from-bar --setup; then
        rm -f "$state/setup-tries"
      elif [ "$(cat "$state/setup-tries" 2> /dev/null || echo 0)" -ge 3 ]; then
        notify-send -a SuccubiOS -i succubus -u critical "The install isn't finished" \
          "The rest of this machine couldn't be downloaded, three times. Run \`deploy\` in a terminal to see why." || true
      fi
    '';
  };

  finishSetup = pkgs.writeShellApplication {
    name = "succubi-finish-setup";
    runtimeInputs = [ pkgs.curl pkgs.libnotify pkgs.coreutils pkgs.util-linux config.systemd.package ];
    text = ''
      # Already switched to the whole system, with this timer still around
      # until the next login.
      [ -e /run/current-system/etc/succubios/setup-pending ] || exit 0

      state="${stateDir}"
      mkdir -p "$state"
      # A deploy already running (this one's last try, or one started by
      # hand): it does the same.
      if [ -e "$state/deploy.lock" ] && ! flock -n "$state/deploy.lock" true; then exit 0; fi

      # After three tries that failed with the machine online, it stops
      # trying by itself: something needs looking at, and one notification
      # every few minutes says nothing more than the first.
      tries=$(cat "$state/setup-tries" 2> /dev/null || echo 0)
      if [ "$tries" -ge 3 ]; then exit 0; fi

      if ! curl -sf --max-time 10 -o /dev/null ${lib.escapeShellArg config.succubios.setupOnlineCheck}; then
        echo "Not online yet: trying again later."
        exit 0
      fi

      count=$(grep -c . /run/current-system/etc/succubios/setup-pending || true)
      # (Said if there's something to say it to: this can start before the
      # shell that shows notifications has, and goes on regardless.)
      if [ "$tries" -eq 0 ]; then
        notify-send -a SuccubiOS -i succubus "Finishing the install" \
          "Downloading the rest of this machine ($count modules beyond the core). Carry on meanwhile: the update icon in the bar shows it, and a notification says when it's done." || true
      fi
      echo $((tries + 1)) > "$state/setup-tries"
      # As a unit of its own, not as this one's child. The deploy ends by
      # switching to the whole system, which has no succubi-finish-setup:
      # systemd stops this service there, and everything it started with
      # it. Run from here, the deploy was killed by its own success, the
      # switch half done. A unit made on the spot belongs to neither
      # system, so nothing stops it.
      systemd-run --user --collect --quiet --unit=succubi-first-deploy \
        --description="Download the rest of this machine" ${firstDeploy}/bin/succubi-first-deploy
    '';
  };
in
{
  options.succubios.deferredModules = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = "The machine's modules a fresh install leaves for its first deploy, as paths under modules/.";
  };

  options.succubios.setupOnlineCheck = lib.mkOption {
    type = lib.types.str;
    default = "https://cache.nixos.org/nix-cache-info";
    description = "What the step that finishes an install fetches to know the machine is online: the cache the rest comes from. (Its test, with no network, points it at a file.)";
  };

  config = {
    # The first deploy has no terminal, so it becomes root through pkexec
    # (system/nix.nix), which has to be in this small system too: it once
    # came with a module that isn't part of the core, and every new
    # machine's first deploy failed for the lack of it.
    assertions = [{
      assertion = config.security.wrappers ? pkexec && config.security.wrappers.pkexec.enable;
      message = "installer/first-boot.nix: the core system has no setuid pkexec, so the deploy that finishes an install can't become root.";
    }];

    # What's still to come, one module a line: the bar says how many
    # (system/nix.nix's succubi-updates reads it).
    environment.etc."succubios/setup-pending".text = lib.concatLines deferred;

    # That first deploy asks for no password (deploy's root half,
    # system/nix.nix): nobody may be at the keyboard when it starts, and
    # the user it runs as has just chosen that password. Only on this
    # first system.
    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        if (action.id == "org.succubios.deploy" && subject.user == "${username}") return polkit.Result.YES;
      });
    '';

    environment.systemPackages = [ finishSetup ];

    systemd.user.services.succubi-finish-setup = {
      description = "Download the rest of this machine (the install's last step)";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${finishSetup}/bin/succubi-finish-setup";
      };
    };
    # A moment after login, for the session and the network to be up, then
    # every few minutes until it's done: offline at first, or a download
    # that failed.
    systemd.user.timers.succubi-finish-setup = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnStartupSec = "45s";
        OnUnitInactiveSec = "5min";
      };
    };
  };
}
