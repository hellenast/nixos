import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services

// Shown on hover over the bar's count: the newest commits not deployed here,
// or that there are none, and a button to check GitHub now.
ColumnLayout {
    spacing: Tokens.spacing.small

    StyledText {
        text: {
            if (NixosUpdates.deploying)
                return "Deploying...";
            if (NixosUpdates.count === 0)
                return "Up to date!";
            return NixosUpdates.count === 1 ? "1 commit not deployed here" : `${NixosUpdates.count} commits not deployed here`;
        }
        font: Tokens.font.body.medium
    }

    Repeater {
        model: NixosUpdates.commits

        StyledText {
            required property string modelData

            Layout.maximumWidth: 420
            text: modelData
            elide: Text.ElideRight
            color: Colours.palette.m3onSurfaceVariant
        }
    }

    StyledText {
        visible: NixosUpdates.count > NixosUpdates.commits.length
        text: `and ${NixosUpdates.count - NixosUpdates.commits.length} more`
        color: Colours.palette.m3onSurfaceVariant
    }

    StyledText {
        visible: NixosUpdates.dirty
        text: "Running uncommitted changes"
        color: Colours.palette.m3onSurfaceVariant
    }

    StyledText {
        visible: NixosUpdates.count > 0 && !NixosUpdates.deploying
        text: "Click the icon to pull and deploy"
        color: Colours.palette.m3outline
    }

    IconTextButton {
        Layout.fillWidth: true
        Layout.topMargin: Tokens.spacing.small
        inactiveColour: Colours.palette.m3primaryContainer
        inactiveOnColour: Colours.palette.m3onPrimaryContainer
        verticalPadding: Tokens.padding.extraSmall
        disabled: NixosUpdates.checking || NixosUpdates.deploying
        text: NixosUpdates.checking ? "Checking GitHub..." : "Check now"
        icon: "refresh"

        onClicked: NixosUpdates.check()
    }
}
