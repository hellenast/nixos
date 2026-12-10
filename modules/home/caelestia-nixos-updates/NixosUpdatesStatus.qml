import QtQuick
import Caelestia.Config
import qs.components
import qs.services

// The bar's count of commits not deployed here: an icon with the number as
// a badge on its corner, shrinking to nothing when there are none. A click
// pulls and deploys them; while that runs, the icon pulses.
Item {
    id: root

    required property color colour
    // The popout shown on hover (bar/popouts/NixosUpdatesPopout.qml).
    readonly property string name: "nixosupdates"
    readonly property bool present: NixosUpdates.count > 0 || NixosUpdates.deploying

    property real shownHeight: present ? icon.implicitHeight + badge.height / 3 : 0

    implicitWidth: icon.implicitWidth
    implicitHeight: Math.round(shownHeight)

    Behavior on shownHeight {
        Anim {
            type: Anim.SlowEffects
        }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: NixosUpdates.deploying ? Qt.BusyCursor : Qt.PointingHandCursor
        onClicked: NixosUpdates.deploy()
    }

    Item {
        anchors.fill: parent
        opacity: root.present ? 1 : 0
        scale: root.present ? 1 : 0.5

        Behavior on opacity {
            Anim {
                type: Anim.DefaultEffects
            }
        }

        Behavior on scale {
            Anim {}
        }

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

            visible: NixosUpdates.count > 0
            x: icon.x + icon.width - width * 2 / 3
            y: icon.y - height / 3
            width: Math.max(height, label.implicitWidth + 6)
            height: label.implicitHeight + 1
            radius: height / 2
            color: Colours.palette.m3primary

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
