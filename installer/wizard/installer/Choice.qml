import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.services

// One of several things to pick from, as a card: an icon, a name, a line
// or two about it. The one picked is filled with the accent colour.
StyledRect {
    id: root

    property string icon
    property string title
    property string subtitle
    // In red under the rest: a reason to think twice.
    property string warning
    property bool selected
    property bool disabled

    signal clicked

    Layout.fillWidth: true
    implicitHeight: row.implicitHeight + Tokens.padding.large * 2
    radius: Tokens.rounding.medium
    color: selected ? Colours.palette.m3primaryContainer : Colours.layer(Colours.palette.m3surfaceContainer, 1)
    opacity: disabled ? 0.5 : 1

    StateLayer {
        radius: root.radius
        disabled: root.disabled
        color: root.selected ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3onSurface
        onClicked: root.clicked()
    }

    RowLayout {
        id: row

        anchors.fill: parent
        anchors.margins: Tokens.padding.large
        spacing: Tokens.spacing.large

        MaterialIcon {
            visible: root.icon.length > 0
            text: root.icon
            fontStyle: Tokens.font.icon.large
            color: root.selected ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3onSurfaceVariant
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall / 2

            StyledText {
                Layout.fillWidth: true
                text: root.title
                font: Tokens.font.body.large
                elide: Text.ElideRight
                color: root.selected ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3onSurface
            }

            StyledText {
                Layout.fillWidth: true
                visible: text.length > 0
                text: root.subtitle
                wrapMode: Text.Wrap
                color: root.selected ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3onSurfaceVariant
            }

            StyledText {
                Layout.fillWidth: true
                visible: text.length > 0
                text: root.warning
                wrapMode: Text.Wrap
                color: Colours.palette.m3error
            }
        }

        MaterialIcon {
            text: root.selected ? "radio_button_checked" : "radio_button_unchecked"
            fontStyle: Tokens.font.icon.medium
            color: root.selected ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3outline
        }
    }
}
