{ lib
, stdenv
, fetchFromGitHub
, python3
, wrapGAppsHook3
, gobject-introspection
, makeWrapper
, makeDesktopItem
, copyDesktopItems
, gtk3
, webkitgtk_4_1
  # Which firmware slot each key is, in reading order (left to right, top to
  # bottom) as the pad sits on the desk, and how many keys a row has. The
  # app draws its key grid from these.
, slotByPosition ? [ 4 8 12 3 7 11 2 6 10 1 5 9 ]
, columns ? 3
}:

# An open-source configurator for the 12-key, 2-knob macro pad sold as "mini
# keyboard" (USB 514c:8850): which key each key and knob sends on each of
# its three profiles, and the per-key lighting. It replaces the vendor's
# Windows program. `macropad-configurator` is the app, `macropad` a
# command-line tool on the same protocol code (macropad.py).
#
# Upstream is a small project by one person, so it's pinned to a commit that
# was read in full. Its interface is in Spanish.
#
# It was written against a pad with the same USB id but another firmware,
# which stores key bindings in a different layout. Written to this pad,
# upstream's records leave every key dead (ch57x-keyboard-tool does the
# same, its issue #194). So the patch below swaps in this pad's layout
# (k884x.py), and `macropad` refuses to write to a pad whose own records
# aren't in it.
let
  # pygobject for the window, tkinter because the protocol code shares a
  # file with upstream's older Tk app and imports it.
  python = python3.withPackages (ps: [ ps.pygobject3 ps.tkinter ]);
  slots = lib.concatMapStringsSep "," toString slotByPosition;
in
stdenv.mkDerivation {
  pname = "macropad-configurator";
  version = "0-unstable-2026-11-25";

  src = fetchFromGitHub {
    owner = "belgatitamiau";
    repo = "macropad-12-Keys-2-Knobs--514c-8850";
    rev = "774e5325ff5e037e29064d42ce15c87d200f92c5";
    hash = "sha256-ZodDVvqKnHxV0u5uI0sRDbt3AJkaqqqn0NcNsk/+u4Q=";
  };

  # - Key bindings are written and read in this pad's record layout
  #   (k884x.py) instead of upstream's. Lighting is switched off: upstream's
  #   lighting records are for the other firmware too, and this pad's
  #   haven't been worked out.
  # - The pad's knobs are shown as the pad reports them. Upstream's pad
  #   can't report them, so it always showed its own saved copy.
  # - The window polled /tmp for JavaScript to run and for a request to
  #   save a screenshot (leftover development hooks, usable by any local
  #   program). Removed.
  # - The backend is a web server on 127.0.0.1, which any page open in a
  #   browser can send requests to. It now only answers its own page, so a
  #   website can't rewrite the pad's keys.
  # - Names for six more key codes (intl1-5, lang1), which this config
  #   uses for the knobs (desktop/macropad.nix).
  # - The backend crashed at startup when the pad couldn't be opened, so
  #   the window never appeared. It now starts and shows "no device".
  patches = [ ./configurator.patch ];

  # The key grid, as this pad sits on the desk. --replace-fail so an
  # upstream change to these lines breaks the build instead of silently
  # leaving the grid in upstream's orientation.
  postPatch = ''
    substituteInPlace linux/webapp/index.html \
      --replace-fail 'const SLOT_BY_POS_ROT = [12,11,10,9,8,7,6,5,4,3,2,1];' \
                     'const SLOT_BY_POS_ROT = [${slots}];' \
      --replace-fail '.keys{display:grid;grid-template-columns:repeat(4,' \
                     '.keys{display:grid;grid-template-columns:repeat(${toString columns},' \
      --replace-fail '.ledgrid{display:grid;grid-template-columns:repeat(4,' \
                     '.ledgrid{display:grid;grid-template-columns:repeat(${toString columns},'
  '';

  nativeBuildInputs = [ wrapGAppsHook3 gobject-introspection makeWrapper copyDesktopItems ];
  buildInputs = [ gtk3 webkitgtk_4_1 ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    app=$out/share/macropad-configurator
    install -Dm644 -t $app linux/server.py linux/webapp_gtk.py linux/configurador-gui.py
    install -Dm644 -t $app/webapp linux/webapp/index.html
    install -Dm644 ${./launcher.py} $app/launcher.py
    install -Dm644 ${./macropad.py} $app/macropad.py
    install -Dm644 ${./k884x.py} $app/k884x.py
    runHook postInstall
  '';

  # Wrapped by hand: the programs are Python files run by the interpreter,
  # not executables the hook would find. The app gets the GTK/WebKit
  # environment; the command-line tool doesn't need it.
  dontWrapGApps = true;
  postFixup = ''
    makeWrapper ${python}/bin/python3 $out/bin/macropad-configurator \
      --add-flags $out/share/macropad-configurator/launcher.py \
      "''${gappsWrapperArgs[@]}"
    makeWrapper ${python}/bin/python3 $out/bin/macropad \
      --add-flags $out/share/macropad-configurator/macropad.py
  '';

  desktopItems = [
    (makeDesktopItem {
      name = "macropad-configurator";
      desktopName = "Macro Pad";
      comment = "Keys, knobs and lighting of the macro pad";
      exec = "macropad-configurator";
      icon = "input-keyboard";
      categories = [ "Settings" "HardwareSettings" ];
    })
  ];

  meta = {
    description = "Configurator for the 12-key, 2-knob 514c:8850 macro pad";
    homepage = "https://github.com/belgatitamiau/macropad-12-Keys-2-Knobs--514c-8850";
    license = lib.licenses.mit;
    mainProgram = "macropad-configurator";
    platforms = lib.platforms.linux;
  };
}
