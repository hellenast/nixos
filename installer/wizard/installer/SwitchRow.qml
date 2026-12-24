import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services

// A yes/no setting: what it is, a line about it, and a switch.
StyledRect {
    id: root

    property string title
    property string subtitle
    // A word in a pill after the title ("after the first boot").
    property string tag
    property bool checked
    property bool disabled

    signal toggled(bool checked)

    Layout.fillWidth: true
    implicitHeight: row.implicitHeight + Tokens.padding.medium * 2
    radius: Tokens.rounding.medium
    color: Colours.layer(Colours.palette.m3surfaceContainer, 1)

    RowLayout {
        id: row

        anchors.fill: parent
        anchors.margins: Tokens.padding.medium
        anchors.leftMargin: Tokens.padding.large
        anchors.rightMargin: Tokens.padding.large
        spacing: Tokens.spacing.large

        ColumnLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall / 2

            RowLayout {
                Layout.fillWidth: true
                spacing: Tokens.spacing.small

                StyledText {
                    text: root.title
                    font: Tokens.font.body.medium
                    opacity: root.disabled ? 0.6 : 1
                }

                StyledRect {
                    visible: root.tag.length > 0
                    implicitWidth: tagText.implicitWidth + Tokens.padding.small * 2
                    implicitHeight: tagText.implicitHeight + Tokens.padding.extraSmall
                    radius: Tokens.rounding.full
                    color: Colours.palette.m3secondaryContainer

                    StyledText {
                        id: tagText

                        anchors.centerIn: parent
                        text: root.tag
                        font: Tokens.font.label.small
                        color: Colours.palette.m3onSecondaryContainer
                    }
                }

                Item {
                    Layout.fillWidth: true
                }
            }

            StyledText {
                Layout.fillWidth: true
                visible: text.length > 0
                text: root.subtitle
                wrapMode: Text.Wrap
                maximumLineCount: 3
                elide: Text.ElideRight
                color: Colours.palette.m3onSurfaceVariant
            }
        }

        StyledSwitch {
            checked: root.checked
            disabled: root.disabled
            cLayer: 2
            // A click sets `checked` itself, which would end its following
            // of root.checked: tied back, since what a click does is the
            // owner's to say (a module may not be allowed to change).
            onToggled: {
                const wanted = checked;
                checked = Qt.binding(() => root.checked);
                root.toggled(wanted);
            }
        }
    }
}
