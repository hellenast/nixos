{ options, pkgs, ... }:

# Niflheim's native Linux client (docs/gaming.md). Niflheim's own script
# installs it into ~/Niflheim, creates its menu entry and the game updates
# itself there, so nothing here installs it.
#
# Its Godot/.NET build links only libc and libm: the display, GPU, audio,
# font and globalization libraries are loaded at runtime, which on NixOS goes
# through nix-ld (system/nix.nix), whose default set has none of them. These
# are the ones the game binary names. GPU drivers come from
# /run/opengl-driver as usual, through libglvnd and the Vulkan loader.
{
  programs.nix-ld.libraries = options.programs.nix-ld.libraries.default ++ (with pkgs; [
    # X11 (XWayland) and Wayland windows
    libX11
    libXcursor
    libXext
    libXi
    libXinerama
    libXrandr
    libXrender
    libxkbcommon
    wayland
    libdecor
    # OpenGL/EGL and Vulkan
    libglvnd
    vulkan-loader
    # Sound
    alsa-lib
    libpulseaudio
    # Godot's D-Bus (screensaver inhibit), fonts, and .NET's ICU
    dbus
    fontconfig
    icu
  ]);
}
