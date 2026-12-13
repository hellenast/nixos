{ lib, buildGoModule, fetchFromGitHub }:

# The Discord bridge's bridgev2 rewrite (../bridges.nix), from its
# development branch (megadiscord): unreleased and not in nixpkgs, so pinned
# to a commit and bumped by hand. Unlike the old bridge it passes for a
# browser to Discord (uTLS) and can solve the login captcha, so Discord stops
# revoking its token the moment it connects. goolm instead of the insecure
# libolm, like the other bridgev2 ones.
#
# Patched to bridge every server on its own (guilds.bridge_all): as shipped,
# it bridges only servers listed by ID in its config. And to fetch history
# slowly (history_fetch_interval) and log out when Discord refuses its token:
# Discord dropped the account's session after a login that fetched every
# channel's history at once.
buildGoModule (finalAttrs: {
  pname = "mautrix-discord-v2";
  version = "0-unstable-2026-12-09";
  rev = "1da265665780da530e84fd396d35e105f63e436a";

  src = fetchFromGitHub {
    owner = "mautrix";
    repo = "discord";
    inherit (finalAttrs) rev;
    hash = "sha256-sNX+RiO798W3k9ZQi5E473Y4cWJcMP9Xqt3xV681L+I=";
  };

  patches = [
    ./mautrix-discord-v2-all-servers.patch
    ./mautrix-discord-v2-slow-history.patch
  ];

  vendorHash = "sha256-4DCKZHoXncgBQOD5DHMnNcu+5V8Ez09LYMncgK1pCME=";
  subPackages = [ "cmd/mautrix-discord" ];
  tags = [ "goolm" ];
  ldflags = [ "-s" "-w" "-X" "main.Commit=${finalAttrs.rev}" ];
  # One upstream test (TestParseAttachmentExpiryParam) depends on the time
  # zone and fails in the sandbox; it fails without the patch too.
  doCheck = false;

  meta = {
    description = "Matrix-Discord puppeting bridge (bridgev2 rewrite)";
    homepage = "https://github.com/mautrix/discord/tree/megadiscord";
    license = lib.licenses.agpl3Only;
    mainProgram = "mautrix-discord";
  };
})
