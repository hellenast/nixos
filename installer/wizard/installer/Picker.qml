pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.components.containers
import qs.components.controls
import qs.services

// One of a long list (time zones, languages): a field to type part of the
// name in, and under it the ones that match, to click.
ColumnLayout {
    id: root

    property string label
    property string icon
    property list<string> options
    property string value
    // How an option reads in the list (a language's code, spelled out).
    property var display: option => option
    // Shown, not for changing: nothing can be typed, so no list comes up.
    property bool disabled

    signal picked(string option)

    readonly property list<string> matches: {
        const typed = field.text.trim().toLowerCase().replace(/ /g, "_");
        if (!typed || field.text === root.display(root.value))
            return [];
        return root.options.filter(o => o.toLowerCase().includes(typed) || root.display(o).toLowerCase().includes(field.text.trim().toLowerCase())).slice(0, 40);
    }

    spacing: Tokens.spacing.extraSmall

    StyledTextField {
        id: field

        Layout.fillWidth: true
        placeholderText: root.label
        leadingIcon: root.icon
        enabled: !root.disabled
        opacity: root.disabled ? 0.6 : 1
        text: root.display(root.value)
        isError: !activeFocus && text !== root.display(root.value)
        // Enter takes the first match.
        onAccepted: {
            if (root.matches.length > 0)
                root.picked(root.matches[0]);
        }
    }

    StyledRect {
        Layout.fillWidth: true
        visible: root.matches.length > 0
        implicitHeight: Math.min(list.contentHeight, 220) + Tokens.padding.small * 2
        radius: Tokens.rounding.medium
        color: Colours.layer(Colours.palette.m3surfaceContainer, 1)

        StyledListView {
            id: list

            anchors.fill: parent
            anchors.margins: Tokens.padding.small
            clip: true
            model: root.matches
            boundsBehavior: Flickable.StopAtBounds

            StyledScrollBar.vertical: StyledScrollBar {
                flickable: list
            }

            delegate: Item {
                id: option

                required property string modelData

                width: list.width
                implicitHeight: name.implicitHeight + Tokens.padding.small * 2

                StateLayer {
                    radius: Tokens.rounding.small
                    onClicked: root.picked(option.modelData)
                }

                StyledText {
                    id: name

                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: Tokens.padding.medium
                    text: root.display(option.modelData)
                }
            }
        }
    }
}
