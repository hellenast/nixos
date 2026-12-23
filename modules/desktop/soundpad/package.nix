{ lib
, rustPlatform
, fetchFromGitHub
, pkg-config
, cmake
, pipewire
, alsa-lib
, openssl
, libGL
, libxkbcommon
, wayland
, libx11
, libxcursor
, libxi
, libxrandr
}:

# PipeWire Soundpad (PWSP): plays sound files into a virtual microphone of
# its own, and on the speakers. Three programs: `pwsp-daemon` does the
# playing, `pwsp-gui` is the window and `pwsp-cli` the command line, both
# talking to the daemon. See desktop/soundpad.nix.
#
# Not in nixpkgs, so it's built here from the release's source.
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "pwsp";
  version = "1.18.1";

  src = fetchFromGitHub {
    owner = "arabianq";
    repo = "pipewire-soundpad";
    tag = "v${finalAttrs.version}";
    hash = "sha256-GkmNGWE4pNC1mzLTfMWN+i88bsg56gxdolyPvtstY4c=";
  };

  cargoHash = "sha256-7J8U92KiC89UzxPs3GJ71nxKBkPtN6tHqJ4GCW6ZYog=";

  # bindgenHook: the PipeWire bindings are generated at build time, with
  # libclang. cmake: the Opus decoder is built from its bundled C source.
  nativeBuildInputs = [ pkg-config cmake rustPlatform.bindgenHook ];
  buildInputs = [ pipewire alsa-lib openssl ];

  # cmake is only there for the Opus crate's own build script; the package
  # itself is built by cargo.
  dontUseCmakeConfigure = true;

  # The .desktop file runs /usr/bin/pwsp-gui, which isn't there on NixOS.
  # --replace-fail so an upstream change to that line breaks the build
  # instead of leaving a launcher entry that starts nothing.
  postPatch = ''
    substituteInPlace pwsp-gui/assets/pwsp-gui.desktop \
      --replace-fail 'Exec=/usr/bin/pwsp-gui' 'Exec=pwsp-gui'
  '';

  # One of the tests makes the default settings, which creates the sounds
  # folder under the home directory, and the build has none.
  preCheck = ''
    export HOME=$(mktemp -d)
  '';

  postInstall = ''
    install -Dm644 pwsp-gui/assets/pwsp-gui.desktop $out/share/applications/pwsp-gui.desktop
    install -Dm644 pwsp-gui/assets/icon.png $out/share/icons/hicolor/256x256/apps/pwsp.png
  '';

  # The window's libraries (Wayland or X11, OpenGL, the keyboard layout)
  # are opened by name while it starts, so nothing in the binary points at
  # them and it would fail to open a window. The other two programs have
  # no window.
  postFixup = ''
    patchelf --add-rpath ${lib.makeLibraryPath [
      libGL libxkbcommon wayland libx11 libxcursor libxi libxrandr
    ]} $out/bin/pwsp-gui
  '';

  meta = {
    description = "Plays sound files through a virtual microphone, on PipeWire";
    homepage = "https://github.com/arabianq/pipewire-soundpad";
    license = lib.licenses.mit;
    mainProgram = "pwsp-gui";
    platforms = lib.platforms.linux;
  };
})
