{ inputs, pkgs, configRoot, ... }:

# sops-nix: decrypts the config repo's secrets/secrets.yaml (age-encrypted,
# safe to commit; configRoot is that repo's folder, flake.nix)
# during activation into /run/secrets/* — a root-only tmpfs, gone on
# reboot. Nothing secret ever lands in the world-readable Nix store.
#
# Decryption needs the age private key on disk *before* the first rebuild
# that uses it; Nix can't create it. See docs/secrets.md for installing the
# key, editing secrets, and rotating to a new key. The matching public key
# is in .sops.yaml.
{
  imports = [ inputs.sops-nix.nixosModules.sops ];

  sops.age.keyFile = "/var/lib/sops-nix/key.txt";

  # The tools docs/secrets.md uses: `sops` to edit and re-encrypt the
  # secrets files, `age-keygen` (part of age) to make a key or print a
  # key's public half.
  environment.systemPackages = [ pkgs.sops pkgs.age ];
  sops.defaultSopsFile = configRoot + "/secrets/secrets.yaml";

  # ProtonVPN's WireGuard config, read by network/protonvpn.nix.
  sops.secrets."protonvpn-conf" = {
    owner = "root";
    mode = "0400";
    # wg-quick, which network/protonvpn.nix reads the config through
    # (`wg-quick strip`), only takes a path ending in ".conf" — the default
    # /run/secrets/protonvpn-conf would fail. Outside /run/secrets: a file
    # in there not named after its secret is reported as "removing secret"
    # on every deploy. sops-nix creates /run/protonvpn and links the file
    # there to the decrypted secret.
    path = "/run/protonvpn/protonvpn.conf";
  };
}
