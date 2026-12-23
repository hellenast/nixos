import QtQuick
import Caelestia.Config
import qs.components
import qs.services

// The bar's count of commits not deployed here, plus wallpaper changes
// waiting on Proton Drive: an icon with the number as a badge on its
// corner. Up to date, the icon is dimmed and has no badge.
// While the popout's Deploy button pulls and deploys them, the icon is
// `sync` instead: a different glyph, not an animation, because a looping
// animation redraws the bar every frame (11-14% of a core on
// hyena-lt-intel), and low-memory machines turn animations off anyway. A
// dot on the bottom left says the running system was built with
// uncommitted changes.
Item {
    id: root

    required property color colour
    // The popout shown on hover (bar/popouts/SuccubiUpdatesPopout.qml).
    readonly property string name: "succubiupdates"

    readonly property bool upToDate: SuccubiUpdates.pending === 0 && !SuccubiUpdates.deploying

    // Room above the icon for the badge's overhang. With an icon above
    // this one (the health icon, home/caelestia.nix), the gap to it is
    // shortened by as much, so the spacing matches the other icons'.
    readonly property real badgeOverhang: badge.height / 3

    implicitWidth: icon.implicitWidth
    implicitHeight: icon.implicitHeight + badgeOverhang

    Item {
        anchors.fill: parent

        MaterialIcon {
            id: icon

            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            text: SuccubiUpdates.deploying ? "sync" : "system_update_alt"
            color: root.colour
            opacity: root.upToDate ? 0.4 : 1

            Behavior on opacity {
                Anim {
                    type: Anim.DefaultEffects
                }
            }
        }

        // The number, on the icon's top right corner.
        Rectangle {
            id: badge

            opacity: SuccubiUpdates.pending > 0 ? 1 : 0
            scale: SuccubiUpdates.pending > 0 ? 1 : 0.5
            x: icon.x + icon.width - width * 2 / 3
            y: icon.y - height / 3
            width: Math.max(height, label.implicitWidth + 6)
            height: label.implicitHeight + 1
            radius: height / 2
            color: Colours.palette.m3primary

            Behavior on opacity {
                Anim {
                    type: Anim.DefaultEffects
                }
            }

            Behavior on scale {
                Anim {}
            }

            StyledText {
                id: label

                anchors.centerIn: parent
                text: SuccubiUpdates.pending > 99 ? "99+" : `${SuccubiUpdates.pending}`
                color: Colours.palette.m3onPrimary
                font.family: Tokens.font.label.small.family
                font.pixelSize: 9
                font.weight: Font.Bold
            }
        }

        // Running uncommitted changes: a dot on the icon's bottom left
        // corner, away from the badge. Full colour even when the icon is
        // dimmed, since it's a warning.
        Rectangle {
            id: dirtyDot

            opacity: SuccubiUpdates.dirty ? 1 : 0
            scale: SuccubiUpdates.dirty ? 1 : 0.5
            width: 6
            height: 6
            radius: 3
            x: icon.x - width / 3
            y: icon.y + icon.height - height * 2 / 3
            color: Colours.palette.m3error

            Behavior on opacity {
                Anim {
                    type: Anim.DefaultEffects
                }
            }

            Behavior on scale {
                Anim {}
            }
        }
    }
}
