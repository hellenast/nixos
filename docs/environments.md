# Environments

An environment keeps one job's things apart from everything else on the machine: its tokens, its private npm registries, its Claude account, its Azure sign-in, its Kubernetes clusters. Inside the environment's folders those are the ones in use. Outside them, none of them are: a personal project doesn't see the job's `GH_TOKEN`, and Claude there is the personal account.

The work laptop has one, `company-a`, for the repositories of the job it's used for.

## Declaring one

In the machine's `hosts/<name>/variables.nix`:

```nix
environments = {
  company-a.folders = [ "projects/company-a" ];
};
```

The folders are under the home folder, and everything inside them belongs too. So one folder per job is enough: every repository cloned into `~/projects/company-a` is in the environment from the start, with nothing to change here. A job with folders in several places lists them all.

The name is what shows in this repo, in the launcher and in the secrets file. It doesn't have to say whose job it is, and this repo being public is a reason for it not to.

## What changes inside the folders

| | Outside | Inside `company-a`'s folders |
|---|---|---|
| Tokens and other variables | the main `env` secret | the `company-a` section's `env`, on top of it |
| npm, pnpm and Bun registries | `~/.npmrc` (the main `npmrc` secret) | the `company-a` section's `npmrc` |
| Claude Code | `~/.claude` | `~/.local/share/environments/company-a/claude` |
| `az` | `~/.azure` | `~/.local/share/environments/company-a/azure` |
| `kubectl`, `helm`, Tilt, kubelogin | `~/.kube/config` | `~/.local/share/environments/company-a/kube/config` |
| Own scripts | | `~/.local/share/environments/company-a/bin`, on `PATH` |

So everything the environment keeps on disk is in one folder, `~/.local/share/environments/<name>`, plus its section of the secrets file.

It's done with environment variables (`CLAUDE_CONFIG_DIR`, `AZURE_CONFIG_DIR`, `KUBECONFIG`, `NPM_CONFIG_USERCONFIG`, and whatever the `env` entry has), set by whichever is the way in:

- **fish** enters the environment when the shell is started in, or `cd`s into, one of its folders, and leaves it on the way out: the variables go back to what they were.
- **`claude`** picks it by the folder it's started in, for when it isn't started from fish.
- **VSCodium** opens the environment's folders in an instance of their own, which runs with the environment's variables: its terminals, its tasks, its extensions, and the Claude panel, which is on the environment's account. `codium <folder>` and the file manager pick the instance by themselves; "VSCodium (company-a)" in the launcher opens it with its last windows. It has its own recent folders and its own extension sign-ins (SonarQube's connected mode, for one).

## Its secrets

`secrets edit` ([secrets.md](secrets.md)) shows a section per environment, under the two main entries:

```yaml
env: |
    # personal tokens, in every shell
npmrc: |
    # personal ~/.npmrc
company-a:
    env: |
        GH_TOKEN=...
        SONAR_TOKEN=...
    npmrc: |
        //registry.example.com/:_authToken=...
```

Anything a program reads from an environment variable can go in an environment's `env`. Git's identity, for one, so that commits in those folders carry the job's name and e-mail:

```
GIT_AUTHOR_NAME=...
GIT_AUTHOR_EMAIL=...
GIT_COMMITTER_NAME=...
GIT_COMMITTER_EMAIL=...
```

`GH_TOKEN` there is also what git uses for GitHub over HTTPS in those folders (the credential helper is set in `apps/dev.nix`). Outside them it isn't set, so a personal repository needs its own: a `GH_TOKEN` in the main `env`, or a credential helper set in that repository.

A section is added to the file by itself when its environment is new; it starts as comments only.

## Setting one up

Once per environment, after the deploy that adds it:

1. Put its tokens in its section: `secrets edit`.
2. Log in to its Claude account: `claude` in one of its folders, then `/login`. The VSCodium instance uses the same login.
3. Sign in again to what it uses, from one of its folders: `az login`, `az aks get-credentials ...`, SonarQube's connected mode in its VSCodium instance.
4. If its repositories share tool versions (the job's Node, say), pin them once for all of them with a `mise.toml` in its folder (`~/projects/company-a/mise.toml`): mise reads it from every folder below. It needs `mise trust` once.

The install stick's `personal-secrets/` ([installing.md](installing.md)) still lands in the two main entries. If what it carried belongs to an environment, move the lines to its section with `secrets edit`.

## Limits

- **It separates; it doesn't lock.** These are environment variables: a program run inside an environment's folders gets its tokens, and nothing stops a command run by hand from pointing at the environment's files from outside. It keeps things from mixing by accident, which is the point; it isn't a sandbox.
- **File > Open Folder** in a window of the main VSCodium instance opens an environment's folder in the main instance, outside the environment: the Claude panel there is the personal account, though a terminal in it still enters the environment. Open these folders with `codium <folder>`, the file manager, or from the environment's own instance.
- **A terminal in the environment's VSCodium instance stays in the environment** when it leaves the folders, since the instance itself runs with the variables.
- **Shells other than fish** aren't switched by folder. `claude` and `codium` are, whatever starts them.
- **Docker** isn't separated: registry logins are in `pass`, for every folder.
- **Tools that write to `~/.claude` themselves**, instead of following `CLAUDE_CONFIG_DIR` (a team's installer adding hooks or skills, say), put them in the personal Claude config. Point them at the environment's Claude folder (`~/.local/share/environments/<name>/claude`) if they have a setting for it; otherwise move what they wrote there afterwards.
