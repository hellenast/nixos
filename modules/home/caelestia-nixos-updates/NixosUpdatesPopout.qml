import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services

// Shown on hover over the bar's count: the newest commits not deployed here,
// or that there are none, and buttons to check GitHub now and to pull and
// deploy them (enabled only when there's something to deploy).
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

    RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: Tokens.spacing.small
        spacing: Tokens.spacing.small

        IconTextButton {
            Layout.fillWidth: true
            inactiveColour: Colours.palette.m3primaryContainer
            inactiveOnColour: Colours.palette.m3onPrimaryContainer
            verticalPadding: Tokens.padding.extraSmall
            disabled: NixosUpdates.checking || NixosUpdates.deploying
            text: NixosUpdates.checking ? "Checking GitHub..." : "Check now"
            icon: "refresh"

            onClicked: NixosUpdates.check()
        }

        // git pull + deploy (deploy-from-bar, polkit asks for the password).
        IconTextButton {
            Layout.fillWidth: true
            inactiveColour: Colours.palette.m3primary
            inactiveOnColour: Colours.palette.m3onPrimary
            verticalPadding: Tokens.padding.extraSmall
            disabled: NixosUpdates.count === 0 || NixosUpdates.checking || NixosUpdates.deploying
            text: NixosUpdates.deploying ? "Deploying..." : "Deploy"
            icon: "system_update_alt"

            onClicked: NixosUpdates.deploy()
        }
    }
}
