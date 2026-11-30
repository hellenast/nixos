{ pkgs, ... }:

# qBittorrent, coloured from the caelestia scheme. With network/protonvpn.nix
# it also gets a "qBittorrent (VPN)" launcher, which is the one magnet links
# and .torrent files open in (see the bottom of this file).
#
# The theming is caelestia's own Qt theming (theme.enableQt,
# home/caelestia.nix): the dots set QT_QPA_PLATFORMTHEME=qtengine, and on
# every scheme change the CLI writes ~/.config/qtengine (the colours, and a
# config naming the Darkly widget style). Neither qtengine nor Darkly is
# installed for the rest of the desktop, so other Qt apps ignore all that
# and draw Qt's built-in light theme; this module hands both to qBittorrent
# alone, on its plugin path. It reads them at startup, so an open
# qBittorrent keeps the old colours until it's restarted.
let
  # qtengine's default for the "tool button style" hint is 4, "follow the
  # style", which isn't a real answer: toolbars then leave room for icons
  # only but draw the labels too, so the labels overlap the next button.
  # 0 is icons only, Qt's own default. caelestia rewrites the whole
  # config.json on every scheme change, so the default is what has to
  # change; qBittorrent's own setting (right-click the toolbar) still
  # overrides it.
  qtengine = pkgs.qtengine.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      for qt in qt5 qt6; do
        substituteInPlace src/$qt/common/config/configmanager.hpp \
          --replace-fail 'int toolButtonStyle = 4;' 'int toolButtonStyle = 0;'
        substituteInPlace src/$qt/common/config/configmanager.cpp \
          --replace-fail '"misc.toolButtonStyle", 4)' '"misc.toolButtonStyle", 0)'
      done
    '';
  });

  # Its .desktop entry runs plain `qbittorrent`, so launcher starts get the
  # wrapper too.
  qbittorrent = pkgs.symlinkJoin {
    name = "qbittorrent-themed";
    paths = [ pkgs.qbittorrent ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/qbittorrent \
        --prefix QT_PLUGIN_PATH : ${qtengine}/lib/qt-6/plugins:${pkgs.darkly}/lib/qt-6/plugins
    '';
  };
in
{
  home.packages = [ qbittorrent ];

  # Magnet links and .torrent files. The first entry that exists wins: the
  # VPN launcher on machines with network/protonvpn.nix, the plain one on
  # the rest.
  xdg.mimeApps.defaultApplications = let
    handlers = [ "protonvpn-qbittorrent.desktop" "org.qbittorrent.qBittorrent.desktop" ];
  in {
    "x-scheme-handler/magnet" = handlers;
    "application/x-bittorrent" = handlers;
  };
}
