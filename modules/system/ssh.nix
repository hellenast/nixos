{ lib, username, sshAuthorizedKeys, ... }:

# The desktop is the master machine: it can log in to every other one over
# SSH, and nothing logs in to it. The keys allowed in are the machine's
# sshAuthorizedKeys: the desktop's, from the shared variables.nix, on every
# machine but the desktop itself, whose own variables.nix empties the list.
# (The cloud server and the Raspberry Pi have their own lists, in
# server/variables.nix and pi/variables.nix, with the same key.)
#
# With an empty list, there's no SSH server at all. Otherwise, keys only:
# no passwords, so the port being open on a café's Wi-Fi only lets in the
# desktop. The key logs in both as the user, for a shell, and as root, so
# the desktop can also deploy to the machine the way it does to the Pi:
#   nixos-rebuild switch --flake path:$HOME/nixos#<name> --target-host root@<name>
lib.mkIf (sshAuthorizedKeys != [ ]) {
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "prohibit-password";
    };
  };

  users.users.${username}.openssh.authorizedKeys.keys = sshAuthorizedKeys;
  users.users.root.openssh.authorizedKeys.keys = sshAuthorizedKeys;
}
