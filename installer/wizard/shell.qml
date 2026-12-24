//@ pragma DefaultEnv QS_NO_RELOAD_POPUP=1
//@ pragma DefaultEnv QSG_RENDER_LOOP=threaded

import QtQuick
import Quickshell
import Caelestia.Config
import qs.components
import qs.services
import qs.installer

// The install window of the live session (installer/live.nix starts it):
// one window, in the shell's colours and with its components, that asks
// what `fresh-install` asks and then runs it (installer/Setup.qml).
ShellRoot {
    FloatingWindow {
        id: win

        title: "Install SuccubiOS"
        color: Colours.palette.m3surface

        implicitWidth: 1040
        implicitHeight: 720
        minimumSize.width: 860
        minimumSize.height: 600

        // The shell's sizes and fonts follow the screen they're on.
        contentItem.Config.screen: screen.name
        contentItem.Tokens.screen: screen.name

        // Closed, the program ends: "Install SuccubiOS" in the launcher
        // opens it again. Not while it installs: the install would stop
        // with it, on a disk already erased.
        onVisibleChanged: {
            if (visible)
                return;
            if (Setup.phase === "installing")
                visible = true;
            else
                Qt.quit();
        }

        Wizard {
            anchors.fill: parent
            onClose: Qt.quit()
        }

        Behavior on color {
            CAnim {}
        }
    }
}
