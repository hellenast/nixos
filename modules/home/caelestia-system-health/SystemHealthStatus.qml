import QtQuick
import Caelestia.Config
import qs.components
import qs.services

// The bar's health icon, just above the deploy icon: a shield, dimmed when
// the backups, snapshots and drives are all fine; full colour when
// something is worth a look, and in the error colour, with a warning
// shield, when something needs doing. A cloud while a backup runs. A
// different glyph per state rather than an animation, like the deploy
// icon, so the bar isn't redrawn every frame.
Item {
    id: root

    required property color colour
    // The popout shown on hover (bar/popouts/SystemHealthPopout.qml).
    readonly property string name: "systemhealth"

    visible: SystemHealth.available
    implicitWidth: icon.implicitWidth
    implicitHeight: icon.implicitHeight

    MaterialIcon {
        id: icon

        anchors.centerIn: parent
        text: {
            if (SystemHealth.backingUp)
                return "cloud_upload";
            if (SystemHealth.level === "error")
                return "gpp_bad";
            if (SystemHealth.level === "warn")
                return "gpp_maybe";
            return "verified_user";
        }
        color: SystemHealth.level === "error" ? Colours.palette.m3error : root.colour
        opacity: SystemHealth.level === "ok" && !SystemHealth.backingUp ? 0.4 : 1

        Behavior on opacity {
            Anim {
                type: Anim.DefaultEffects
            }
        }
    }
}
