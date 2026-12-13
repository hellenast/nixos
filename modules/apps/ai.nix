{ pkgs, ... }:

{
  environment.systemPackages = with pkgs; [
    # Claude Code, Anthropic's CLI coding agent. The nixpkgs package disables
    # its self-updater (the store is read-only), so it updates with nixpkgs.
    #
    # Mainly here for `claude rc` (remote control): it runs a session on this
    # machine, with local files and tools, that can be driven from the Claude
    # phone app or claude.ai/code. Needs a claude.ai subscription login
    # (`claude` → `/login`), not an API key.
    claude-code

    # Antigravity CLI (`agy`), Google's Gemini agent, as a second AI. It
    # replaced Gemini CLI for free and Google AI Pro/Ultra accounts (nixpkgs
    # marks gemini-cli for removal). It has no VSCodium extension: it runs in
    # the editor's terminal. Login with the Google account on first start.
    # It shares Claude's memory (apps/ai-memory.nix, docs/ai-memory.md).
    antigravity-cli
  ];
}
