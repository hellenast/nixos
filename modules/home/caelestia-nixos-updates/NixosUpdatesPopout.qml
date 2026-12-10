import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.services

// Shown on hover over the bar's count: the newest commits not deployed here.
ColumnLayout {
    spacing: Tokens.spacing.small

    StyledText {
        text: NixosUpdates.deploying ? "Deploying..." : NixosUpdates.count === 1 ? "1 commit not deployed here" : `${NixosUpdates.count} commits not deployed here`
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
        visible: !NixosUpdates.deploying
        text: "Click to pull and deploy"
        color: Colours.palette.m3outline
    }
}
