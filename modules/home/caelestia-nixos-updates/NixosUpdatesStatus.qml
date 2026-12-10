import QtQuick
import Caelestia.Config
import qs.components
import qs.services

// The bar's count of commits not deployed here: an icon with the number as
// a badge on its corner, the icon alone when there are none. A click pulls
// and deploys them; while that runs, the icon pulses.
Item {
    id: root

    required property color colour
    // The popout shown on hover (bar/popouts/NixosUpdatesPopout.qml).
    readonly property string name: "nixosupdates"
    readonly property bool pending: NixosUpdates.count > 0 && !NixosUpdates.deploying

    // Room above the icon for the badge's overhang.
    implicitWidth: icon.implicitWidth
    implicitHeight: icon.implicitHeight + badge.height / 3

    MouseArea {
        anchors.fill: parent
        enabled: root.pending || NixosUpdates.deploying
        cursorShape: NixosUpdates.deploying ? Qt.BusyCursor : Qt.PointingHandCursor
        onClicked: NixosUpdates.deploy()
    }

    Item {
        anchors.fill: parent

        MaterialIcon {
            id: icon

            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            text: "system_update_alt"
            color: root.colour

            SequentialAnimation on opacity {
                running: NixosUpdates.deploying
                alwaysRunToEnd: true
                loops: Animation.Infinite

                Anim {
                    from: 1
                    to: 0.3
                    duration: Tokens.anim.durations.large
                    easing: Tokens.anim.standardAccel
                }
                Anim {
                    from: 0.3
                    to: 1
                    duration: Tokens.anim.durations.large
                    easing: Tokens.anim.standardDecel
                }
            }
        }

        // The number, on the icon's top right corner.
        Rectangle {
            id: badge

            opacity: NixosUpdates.count > 0 ? 1 : 0
            scale: NixosUpdates.count > 0 ? 1 : 0.5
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
                text: NixosUpdates.count > 99 ? "99+" : `${NixosUpdates.count}`
                color: Colours.palette.m3onPrimary
                font.family: Tokens.font.label.small.family
                font.pixelSize: 9
                font.weight: Font.Bold
            }
        }
    }
}
