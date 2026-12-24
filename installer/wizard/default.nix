# The install window (the live session's "Install SuccubiOS",
# installer/live.nix): a Quickshell program of its own, written with the
# caelestia shell's components, so it looks like the rest of the desktop.
# It asks what `fresh-install` asks in a terminal, then runs that same
# script with the answers (fresh-install.sh --describe and --answers).
#
# A program next to the shell rather than a page in it: the shell package
# then stays the one every installed machine has, and installing doesn't
# build another.
{ lib, runCommand, makeWrapper, makeDesktopItem, shell, freshInstall, jq, coreutils, util-linux }:

let
  # Quickshell as the shell's own wrapper runs it, with the same modules.
  qs = lib.findFirst (input: lib.hasPrefix "quickshell" (lib.getName input))
    (throw "installer/wizard: no quickshell among caelestia-shell's build inputs")
    shell.buildInputs;

  desktopItem = makeDesktopItem {
    name = "succubi-installer";
    desktopName = "Install SuccubiOS";
    comment = "Install this system on this machine";
    exec = "succubi-installer";
    icon = "succubus";
    categories = [ "System" ];
  };
in
runCommand "succubi-installer" { nativeBuildInputs = [ makeWrapper ]; } ''
  conf=$out/share/succubi-installer
  mkdir -p $conf $out/bin $out/share/applications

  # The shell's own folders, under the names its files import them by
  # (qs.components, qs.services, qs.utils), next to this program's.
  for dir in components services utils assets modules daemons; do
    ln -s ${shell}/share/caelestia-shell/$dir $conf/$dir
  done
  cp ${./shell.qml} $conf/shell.qml
  cp -r ${./installer} $conf/installer

  # What the shell's wrapper sets (its nix/default.nix), with this
  # program's folder in place of the shell's. sudo isn't among the
  # programs added: the one that works is the system's (/run/wrappers),
  # which the session's PATH has; a copy from the store can't become root.
  makeWrapper ${qs}/bin/qs $out/bin/succubi-installer \
    --prefix PATH : ${lib.makeBinPath (shell.propagatedBuildInputs ++ [ freshInstall jq coreutils util-linux ])} \
    --prefix NIXPKGS_QT6_QML_IMPORT_PATH : ${shell.plugin}/lib/qt-6/qml \
    --set CAELESTIA_LIB_DIR ${shell.extras}/lib \
    --add-flags "-p $conf"

  ln -s ${desktopItem}/share/applications/succubi-installer.desktop $out/share/applications/
''
