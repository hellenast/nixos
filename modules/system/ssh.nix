{ lib, username, sshAuthorizedKeys, ... }:

# Remote access: an SSH server that lets in the public keys in the machine's
# sshAuthorizedKeys (variables.nix), as the user, for a shell, and as root,
# so the machine holding the key can also deploy to this one:
#   nixos-rebuild switch --flake <config repo>#<name> --target-host root@<name>
#
# With an empty list, which is how a machine starts, there's no SSH server
# at all. Otherwise, keys only: no passwords.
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
