{ lib
, rustPlatform
, fetchFromGitHub
, pkg-config
, cmake
, pipewire
, alsa-lib
, openssl
, dbus
, libGL
, libxkbcommon
, wayland
, libx11
, libxcb
, libxcursor
, libxi
, libxrender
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

  # The window ran its file pickers ("+" and "Play file") on the thread
  # that draws it, so it froze for as long as a picker was open, and
  # Hyprland put its "Application Not Responding" box over the picker.
  # They run on a thread of their own now; the patch has tests for it.
  #
  # It also gives the pickers titles. "+" takes a folder, not files, and
  # the picker had nothing to say so: the files in it just can't be
  # selected.
  patches = [ ./file-dialogs.patch ];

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

  # The window opens some libraries by name while it runs, so nothing in
  # the binary points at them: Wayland or X11, OpenGL and the keyboard
  # layout to open a window at all, and D-Bus for the file picker behind
  # "+" and "Play file" (the desktop's own, asked for through the portal).
  # A missing one doesn't stop the build or the start: the window just
  # doesn't open, or the button does nothing. The other two programs have
  # no window.
  postFixup = ''
    patchelf --add-rpath ${lib.makeLibraryPath [
      dbus libGL libxkbcommon wayland libx11 libxcb libxcursor libxi libxrender
    ]} $out/bin/pwsp-gui
  '';

  # Every library the window names (the binary holds them as plain text,
  # "libdbus-1.so.3") has to be somewhere it looks. Catches the list above
  # falling behind a new version, which nothing else would: 1.18.1 was
  # first packaged here without D-Bus, and "+" silently did nothing.
  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    missing=
    for name in $(strings -n 6 $out/bin/pwsp-gui | grep -oE 'lib[A-Za-z0-9_+-]+\.so\.[0-9]+' | sort -u); do
      found=
      for dir in $(patchelf --print-rpath $out/bin/pwsp-gui | tr : ' '); do
        if [ -e "$dir/$name" ]; then found=1; fi
      done
      if [ -z "$found" ]; then missing+=" $name"; fi
    done
    if [ -n "$missing" ]; then
      echo "pwsp-gui opens these by name and wouldn't find them:$missing" >&2
      echo "Add their packages to the list in postFixup." >&2
      exit 1
    fi
    runHook postInstallCheck
  '';

  meta = {
    description = "Plays sound files through a virtual microphone, on PipeWire";
    homepage = "https://github.com/arabianq/pipewire-soundpad";
    license = lib.licenses.mit;
    mainProgram = "pwsp-gui";
    platforms = lib.platforms.linux;
  };
})
