import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services

// Shown on hover over the health icon: one line per check (the backup,
// the snapshots, each drive, btrfs) with what it found, and buttons to
// check again now and to back up now.
ColumnLayout {
    spacing: Tokens.spacing.small

    StyledText {
        text: {
            if (SystemHealth.level === "error")
                return "Something needs attention";
            if (SystemHealth.level === "warn")
                return "Mostly fine";
            return "All good!";
        }
        font: Tokens.font.body.medium
    }

    Repeater {
        model: SystemHealth.items

        RowLayout {
            required property var modelData

            Layout.maximumWidth: 460
            spacing: Tokens.spacing.small

            MaterialIcon {
                Layout.alignment: Qt.AlignTop
                text: {
                    switch (modelData.level) {
                    case "error":
                        return "error";
                    case "warn":
                        return "warning";
                    case "off":
                        return "remove_circle";
                    default:
                        return "check_circle";
                    }
                }
                color: modelData.level === "error" ? Colours.palette.m3error : modelData.level === "ok" ? Colours.palette.m3primary : Colours.palette.m3onSurfaceVariant
            }

            StyledText {
                Layout.fillWidth: true
                text: `${modelData.name}: ${modelData.text}`
                wrapMode: Text.Wrap
                color: modelData.level === "ok" ? Colours.palette.m3onSurfaceVariant : Colours.palette.m3onSurface
            }
        }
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
            disabled: SystemHealth.checking
            text: SystemHealth.checking ? "Checking..." : "Check now"
            icon: "refresh"

            onClicked: SystemHealth.check()
        }

        IconTextButton {
            visible: SystemHealth.canBackUp
            Layout.fillWidth: true
            inactiveColour: Colours.palette.m3primary
            inactiveOnColour: Colours.palette.m3onPrimary
            verticalPadding: Tokens.padding.extraSmall
            disabled: SystemHealth.backingUp
            text: SystemHealth.backingUp ? "Backing up..." : "Back up now"
            icon: "cloud_upload"

            onClicked: SystemHealth.backUp()
        }
    }
}
