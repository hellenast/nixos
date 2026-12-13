import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services

// Shown on hover over the bar's count: the newest commits not deployed here,
// the wallpaper changes waiting on Proton Drive, or that there are none, and
// buttons to check now and to pull and deploy them (enabled only when
// there's something to deploy; with only wallpapers, Deploy just brings
// those down).
ColumnLayout {
    spacing: Tokens.spacing.small

    StyledText {
        text: {
            if (NixosUpdates.deploying)
                return "Deploying...";
            if (NixosUpdates.pending === 0)
                return "Up to date!";
            if (NixosUpdates.count === 0)
                return "No commits to deploy";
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

    // Wallpaper changes, one line: "Wallpapers: 2 new, 1 removed".
    StyledText {
        visible: NixosUpdates.wallpaperChanges > 0
        Layout.maximumWidth: 420
        wrapMode: Text.Wrap
        text: {
            const parts = [];
            if (NixosUpdates.wallpapersAdded.length > 0)
                parts.push(`${NixosUpdates.wallpapersAdded.length} new`);
            if (NixosUpdates.wallpapersChanged.length > 0)
                parts.push(`${NixosUpdates.wallpapersChanged.length} changed`);
            if (NixosUpdates.wallpapersRemoved.length > 0)
                parts.push(`${NixosUpdates.wallpapersRemoved.length} removed`);
            return `Wallpapers on Proton Drive: ${parts.join(", ")}`;
        }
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
            text: NixosUpdates.checking ? "Checking..." : "Check now"
            icon: "refresh"

            onClicked: NixosUpdates.check()
        }

        // git pull + deploy (deploy-from-bar, polkit asks for the password).
        IconTextButton {
            Layout.fillWidth: true
            inactiveColour: Colours.palette.m3primary
            inactiveOnColour: Colours.palette.m3onPrimary
            verticalPadding: Tokens.padding.extraSmall
            disabled: NixosUpdates.pending === 0 || NixosUpdates.checking || NixosUpdates.deploying
            text: NixosUpdates.deploying ? "Deploying..." : "Deploy"
            icon: "system_update_alt"

            onClicked: NixosUpdates.deploy()
        }
    }
}
