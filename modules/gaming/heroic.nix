{ pkgs, ... }:

# Heroic Games Launcher: the Epic Games, GOG and Amazon Prime Gaming
# libraries, and any other Windows game added by hand, without Steam.
# Signing in to the stores and installing games happen inside it — see
# docs/gaming.md.
{
  environment.systemPackages = [
    # Heroic runs in an environment of its own, like Steam's, and looks in
    # there for what a game's settings can turn on: GameMode
    # (`gamemoderun`), MangoHud and gamescope. Without them in it, those
    # three switches do nothing. GameMode's service, and MangoHud's
    # settings and its Super+H, are gaming/steam.nix's.
    #
    # Wine and Proton are Heroic's own to fetch (its Wine Manager, or
    # gaming/protonplus.nix), into ~/.config/heroic/tools: nothing of them
    # is installed here.
    (pkgs.heroic.override {
      extraPkgs = pkgs: [ pkgs.gamemode pkgs.mangohud pkgs.gamescope ];
    })
  ];
}
