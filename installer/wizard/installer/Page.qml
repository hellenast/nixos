import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.components.containers
import qs.components.controls
import qs.services

// One page of questions: a title, a line under it saying what the page is
// for, and its content, which scrolls when it's taller than the window.
Item {
    id: root

    property string title
    property string subtitle
    default property alias content: column.data
    property alias spacing: column.spacing

    ColumnLayout {
        id: header

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Tokens.spacing.extraSmall

        StyledText {
            Layout.fillWidth: true
            text: root.title
            font: Tokens.font.headline.medium
        }

        StyledText {
            Layout.fillWidth: true
            visible: text.length > 0
            text: root.subtitle
            wrapMode: Text.Wrap
            color: Colours.palette.m3onSurfaceVariant
            font: Tokens.font.body.medium
        }
    }

    StyledFlickable {
        id: flickable

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: header.bottom
        anchors.bottom: parent.bottom
        anchors.topMargin: Tokens.spacing.large

        clip: true
        contentHeight: column.implicitHeight + column.y
        boundsBehavior: Flickable.StopAtBounds

        StyledScrollBar.vertical: StyledScrollBar {
            flickable: flickable
        }

        ColumnLayout {
            id: column

            // Room above for a text field's label, which sits on its
            // top edge.
            y: Tokens.padding.small
            width: flickable.width - Tokens.padding.medium
            spacing: Tokens.spacing.medium
        }
    }
}
