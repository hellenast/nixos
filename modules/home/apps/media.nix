{ pkgs, ... }:

# Media playback, image viewing and editing, webcam and screen recording.
{
  home.packages = with pkgs; [
    # nixpkgs' VLC bundles its own ffmpeg, so the common codecs
    # (H.264/H.265/VP9/AV1, AAC/MP3/FLAC, ...) need no extra packages.
    vlc      # video + audio player (default for both, see below)
    # GNOME's image viewer: zoom, rotate, next/previous in the folder, and
    # nothing else. The default for images (see below), which used to open
    # in Drawing, an editor. A libadwaita app, so caelestia's GTK theming
    # colours it (apps/calculator.nix explains how).
    loupe
    krita    # image editing
    # Quick crop/rotate/annotate; also opens after region screenshots
    # (home/hyprland.nix). Chosen over Pinta, which pulls in a .NET runtime.
    drawing
    # Webcam snapshots/video with effects. Replaces cheese, which hangs on
    # Hyprland: its preview uses the deprecated Clutter toolkit, whose
    # Wayland backend is broken, and nixpkgs doesn't build Clutter's X11
    # backend to fall back to.
    webcamoid
    # Recording and streaming with scenes and sources (screen, windows,
    # webcam, mic). For a quick screen clip, caelestia's own recorder is
    # enough.
    obs-studio
  ];

  # xdg.mimeApps itself is switched on in home/default.nix.
  xdg.mimeApps = {
    defaultApplications = {
      "image/png" = [ "org.gnome.Loupe.desktop" ];
      "image/jpeg" = [ "org.gnome.Loupe.desktop" ];
      "image/gif" = [ "org.gnome.Loupe.desktop" ];
      "image/webp" = [ "org.gnome.Loupe.desktop" ];
      "image/avif" = [ "org.gnome.Loupe.desktop" ];
      "image/heic" = [ "org.gnome.Loupe.desktop" ];
      "image/jxl" = [ "org.gnome.Loupe.desktop" ];
      "image/bmp" = [ "org.gnome.Loupe.desktop" ];
      "image/tiff" = [ "org.gnome.Loupe.desktop" ];
      "image/svg+xml" = [ "org.gnome.Loupe.desktop" ];
      "image/vnd.microsoft.icon" = [ "org.gnome.Loupe.desktop" ];
      "video/mp4" = [ "vlc.desktop" ];
      "video/x-matroska" = [ "vlc.desktop" ];
      "video/webm" = [ "vlc.desktop" ];
      "video/quicktime" = [ "vlc.desktop" ];
      "video/mpeg" = [ "vlc.desktop" ];
      "video/x-msvideo" = [ "vlc.desktop" ];
      "video/ogg" = [ "vlc.desktop" ];
      "audio/mpeg" = [ "vlc.desktop" ];
      "audio/mp4" = [ "vlc.desktop" ];
      "audio/flac" = [ "vlc.desktop" ];
      "audio/ogg" = [ "vlc.desktop" ];
      "audio/x-wav" = [ "vlc.desktop" ];
      "audio/aac" = [ "vlc.desktop" ];
      "audio/x-m4a" = [ "vlc.desktop" ];
    };
  };
}
