# Secrets

Two kinds: the machines' secrets, below, which live in the machine's config repo (`~/.succubi-os/secrets/`, [getting-started.md](getting-started.md)), and [your own](#your-own-secrets-homesecretsnix) (work and personal tokens). A new install has none of the first kind, and `system/secrets.nix` left out, until [you start them](#starting-a-configs-secrets).

## Which secret goes where

| Secret | Kept in | Why there |
|---|---|---|
| Tokens you create and use yourself: private npm registries, GitHub, SonarCloud/SonarQube, Azure DevOps, API keys | Your own secrets (`home/secrets.nix`): a job's in its environment's section, the rest in the main entries | Long-lived and personal: encrypted for a key only you hold, decrypted only while you're logged in. A job's are in use only inside its folders ([environments.md](environments.md)). |
| ProtonVPN WireGuard config | `secrets/secrets.yaml` (`system/secrets.nix`) | Read by a root service at boot, before anyone logs in, and the same on every machine: the shared machine key. |
| The backup repository's password | pass (`system/backup.nix`) | Made per machine on the first backup and read by the nightly run at 04:00, usually with nobody logged in. |
| Docker registry logins | pass, through `docker-credential-pass` (`apps/dev.nix`) | Docker only stores logins through a credential helper program; pass is one, and already encrypted. |
| Sign-in sessions the tools keep themselves: `az`, kubelogin, Tilt, Claude Code, Proton Drive | Each tool's own files | Rewritten by the tool on every refresh, and they expire. The full-disk encryption covers them; there's no long-lived token to move. |

Not covered by any of these: a project's own `.env` files, which stay plain text in the project's folder. Keep long-lived secrets out of them where the project allows (an `NPM_TOKEN`-style variable from your own secrets' `env` instead), and leave them out of git.

Secrets are managed with [sops-nix](https://github.com/Mic92/sops-nix) (`modules/system/secrets.nix`, which also installs the `sops` and `age-keygen` commands used below). SuccubiOS's own modules read one: the ProtonVPN WireGuard config ([protonvpn.md](protonvpn.md)), in `secrets/secrets.yaml`. A module of your own can declare more.

## How it works

The config repo's `secrets/secrets.yaml` is encrypted for one age public key, declared in its `.sops.yaml`. It's safe to keep in a repo others can read — only the matching private key can decrypt it, and that key never touches the repo. At system activation, sops-nix decrypts each secret into a root-only file under `/run/secrets/` (a tmpfs, gone on reboot), so nothing secret ever lands in the world-readable Nix store.

Because decryption happens during activation, the private key must already be on disk at `/var/lib/sops-nix/key.txt` (root-only, `0400`) **before** the first rebuild that uses it. Nix can't put it there. On a fresh install, `fresh-install.sh` puts it there if it finds it on the install stick, and otherwise leaves the secrets modules out until the key is back ([installing.md](installing.md)).

## Installing the key on a machine

From a backup of the key:

```
sudo install -D -m 0400 -o root -g root <age-key-file> /var/lib/sops-nix/key.txt
```

Check it's the right one: `sudo age-keygen -y /var/lib/sops-nix/key.txt` should print the public key in `.sops.yaml`.

## Starting a config's secrets

In the config repo (`cd ~/.succubi-os`), once:

```
nix shell nixpkgs#age nixpkgs#sops     # the two commands, until system/secrets.nix is installed
age-keygen -o key.txt                  # prints the public key: age1...
sudo install -D -m 0400 -o root -g root key.txt /var/lib/sops-nix/key.txt
```

Keep a copy of `key.txt` somewhere safe that isn't this disk (a password manager, the install stick), then delete it here: nothing in the repo may hold it. Say which key the files are for, in `.sops.yaml`:

```yaml
creation_rules:
  - path_regex: secrets/.*\.yaml$
    age: age1...the public key...
```

Make the file with its first secret (`mkdir secrets`, then `sops secrets/secrets.yaml`: [Editing a secret](#editing-a-secret)); for ProtonVPN that's `protonvpn-conf` ([protonvpn.md](protonvpn.md)). Then take `system/secrets.nix`, and the modules that need it, out of the machine's `disabledModules`, `git add` the new files and `deploy`.

## New machine or lost key

1. Generate a new keypair (`age-keygen -o key.txt`) and install the private key as above.
2. Put the new public key in `.sops.yaml`.
3. Re-encrypt for it: `sops updatekeys secrets/secrets.yaml`. This needs the *old* key to read the file; if that's gone, recreate the secrets from scratch (for ProtonVPN, download a new WireGuard config — [protonvpn.md](protonvpn.md)).

## Editing a secret

```
SOPS_AGE_KEY_FILE=/path/to/key.txt sops secrets/secrets.yaml
```

(or without the variable if the key is at sops' default lookup path). It opens the decrypted file in `$EDITOR` and re-encrypts on save. Deploy as usual afterwards ([deploying.md](deploying.md)).

## Your own secrets (`home/secrets.nix`)

Tokens that belong to a person rather than to the machines — a private npm registry's, GitHub's, SonarCloud's, a cloud CLI's — get their own sops file, encrypted for an age key only that person holds. `secrets/secrets.yaml` above is readable by everyone with the shared machine key, so these stay out of it. Neither the key nor the encrypted file is in this repo: both live in `~/.config/sops`.

**Setting it up**, once per user:

1. `secrets init` makes the key (`~/.config/sops/age/keys.txt`) and the encrypted file (`~/.config/sops/secrets.yaml`). If there's an `~/.npmrc` already, it becomes the file's `npmrc` entry, and the plain file is removed once the encrypted copy has been read back and matches it.
2. `secrets key` prints the key. Keep a copy outside this machine (Bitwarden): without it, the file can't be read again. The nightly backup ([backups.md](backups.md)) also holds both, inside its encrypted repository.
3. `secrets edit` opens the file decrypted in `$EDITOR` (nano if unset) and re-encrypts it on save. It has two entries:
   - **`env`**: `KEY=value` lines, exported in every fish shell. For example `GH_TOKEN` (used by `gh`, and by git over HTTPS to GitHub through gh), `SONAR_TOKEN` (sonar-scanner), `NPM_TOKEN`, `AZURE_DEVOPS_EXT_PAT`.
   - **`npmrc`**: the whole of `~/.npmrc`, registries and tokens included. It's linked to `~/.npmrc`, so npm finds it where it always does.

   On a machine with environments ([environments.md](environments.md)), each has a section with the same two entries under its name. Those are in use only inside the environment's folders: its `env` on top of the main one, its `npmrc` instead of `~/.npmrc`.

Changes apply as soon as `secrets edit` exits, in new shells.

**Moving tokens out of plain-text files.** `secrets init` takes `~/.npmrc` in by itself (step 1), and on a fresh install the `env` and `npmrc` collected on the install stick before the old system was erased, which `fresh-install.sh` left in `~/.config/sops/incoming` ([installing.md](installing.md)); the plain copies are removed once the encrypted ones have been read back and match. Copy the others into `secrets edit`, then delete the old file: `~/.git-credentials`, once `GH_TOKEN` is in place. A plain `~/.npmrc` that shows up later, where the link should be, is never deleted: it's moved to `~/.npmrc.before-secrets`, and `secrets edit` says so. Move its lines into the `npmrc` entry, then delete it. Rotate any token that ever sat in a plain-text file or was pasted somewhere it shouldn't have been.

**How it works.** At login, and on every home-manager activation, sops-nix decrypts the file into `$XDG_RUNTIME_DIR` (a tmpfs, only this user's, gone on logout) and links each entry from `~/.config/sops-nix/secrets/`. Until `secrets init` has run, that step is skipped. The one file left on disk unencrypted is the age key itself (mode 0600, on the LUKS-encrypted disk); everything it protects stays encrypted at rest.

**Limits.** Anything the shell exports is visible to every program run from it, npm install scripts included; keep long-lived, high-privilege tokens out of `env` when a short-lived one will do. Apps that store tokens through the desktop keyring (libsecret) — VSCodium extensions, among others — aren't covered: there's no keyring service here.
