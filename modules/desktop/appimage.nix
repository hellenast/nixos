{ lib, username, ... }:

# AppImages open with a double click, as downloaded: no `chmod +x`, no
# Properties → "Allow this file to run as a program", no terminal.
#
# An AppImage is a Linux program with its own files packed inside it,
# built to start on a distribution that keeps its libraries and its loader
# in the usual places (/lib64, /usr/lib). NixOS has neither there, so
# started as it is, one fails with "No such file or directory", or "Could
# not start dynamically linked executable". appimage-run is nixpkgs' way
# around that: it unpacks the AppImage (once, into
# ~/.cache/appimage-run/<its sha256>) and runs it in a sandbox laid out
# like such a distribution, with the libraries AppImages expect from one.
# Nothing clears that cache: an AppImage that's deleted, or replaced by a
# newer one, leaves its unpacked copy there.
{
  programs.appimage = {
    enable = true;
    # One marked as a program is started by Thunar as one, and by a shell
    # (`./Some.AppImage`). The kernel then hands it to appimage-run
    # instead of running it itself (binfmt_misc, which knows an AppImage
    # by the "AI" the format puts after the ELF header).
    binfmt = true;
  };

  # One not marked as a program, which is how a browser saves it, is a
  # file Thunar opens with whatever opens its type. appimage-run brings a
  # menu entry for these two types, hidden from the launcher; here it's
  # made the one that opens them, rather than left to whichever app also
  # says it opens programs or disk images (a type-1 AppImage is an ISO
  # image too). It reads the file itself, so it doesn't need it marked.
  home-manager.users.${username}.xdg.mimeApps.defaultApplications = lib.genAttrs [
    "application/vnd.appimage"
    "application/x-iso9660-appimage"
  ] (_: [ "appimage-run.desktop" ]);
}
