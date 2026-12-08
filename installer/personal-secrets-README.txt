YOUR OWN TOKENS, BEFORE THE OLD SYSTEM IS ERASED

The install wipes the whole disk. Tokens that only exist on the old system
(a private npm registry's, GitHub's, SonarCloud's, ...) go in the two files
in this folder first. The install carries them to the new system, where
they are encrypted.

1. While the old system is still running, fill in:

   npmrc   A copy of your ~/.npmrc, as it is:
               cp ~/.npmrc <this folder>/npmrc

   env     One KEY=value per line, for tokens that programs read from
           environment variables. For example:
               GH_TOKEN=ghp_...
               SONAR_TOKEN=...
               NPM_TOKEN=...
           Where to look for them on the old system: ~/.git-credentials,
           ~/.config/gh/hosts.yml, exports in ~/.bashrc, ~/.zshrc or
           ~/.config/fish, and a project's .env files.

   Leave a file empty if you have nothing for it.

2. Boot from this stick and install (sudo fresh-install). It says which of
   the two files it found.

3. After the first login on the new system, in a terminal:
               secrets init
   This encrypts both and removes the plain copies from the new system.
   Then `secrets key` prints your key: keep a copy in your password
   manager. Without it the encrypted file can't be read again.

4. Plug this stick in again and empty the two files here. Until then, the
   tokens are on this stick in plain text: keep it with you.

Only these two files are carried over. Anything else you want to keep
from the old system (SSH keys, documents) needs its own copy elsewhere.
