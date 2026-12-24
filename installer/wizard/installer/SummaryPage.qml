pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services

// Everything chosen, to read once more, and the switch that unlocks the
// one button that erases the disk (under the page, where Next was:
// Wizard.qml).
Page {
    id: root

    readonly property var d: Setup.diskInfo
    readonly property list<var> rows: [
        { icon: "computer", label: "Machine", value: Setup.newMachine ? `${Setup.newName}, a new ${Setup.laptop ? "laptop" : "desktop"}${Setup.host ? ` set up like ${Setup.host}` : ""}` : `${Setup.host} (${Setup.laptop ? "laptop" : "desktop"})` },
        { icon: "person", label: "For", value: `${Setup.fullName} (${Setup.username}), ${Setup.timeZone.replace(/_/g, " ")}, ${Setup.locale.replace(/\..*$/, "")}` },
        { icon: "keyboard", label: "Keyboard", value: Setup.keyboard.name },
        { icon: "hard_drive", label: "Disk", value: d ? `${d.model || "Disk"}, ${d.size} (${d.device}), encrypted` : "" },
        { icon: "extension", label: "Installed now", value: Setup.info.coreInstall ? "The desktop itself" + (Setup.info.stick ? ", copied from this stick: a few minutes, no internet needed" : ", downloaded: a few GB") : "Everything, downloaded and built now: an hour or more" },
        { icon: "cloud_download", label: "After the first login", value: !Setup.info.coreInstall || Setup.deferred === 0 ? "Nothing more" : `${Setup.deferred} more ${Setup.deferred === 1 ? "module" : "modules"}, downloaded in the background once online` },
        { icon: "terminal", label: "Remote access", value: Setup.ssh ? "Allowed for the keys the config lists" : "Off" }
    ]

    title: "Ready to install"
    subtitle: "Nothing has been changed yet. Back changes any of this."

    Repeater {
        model: root.rows

        RowLayout {
            id: row

            required property var modelData

            Layout.fillWidth: true
            spacing: Tokens.spacing.large

            MaterialIcon {
                Layout.alignment: Qt.AlignTop
                text: row.modelData.icon
                fontStyle: Tokens.font.icon.medium
                color: Colours.palette.m3primary
            }

            StyledText {
                Layout.alignment: Qt.AlignTop
                Layout.preferredWidth: 170
                text: row.modelData.label
                font: Tokens.font.body.medium
                color: Colours.palette.m3onSurfaceVariant
            }

            StyledText {
                Layout.fillWidth: true
                text: row.modelData.value
                font: Tokens.font.body.medium
                wrapMode: Text.Wrap
            }
        }
    }

    Note {
        visible: !Setup.info.online && !(Setup.info.stick && Setup.info.coreInstall)
        error: true
        icon: "wifi_off"
        text: "This computer isn't online, and this install downloads what it installs. Connect it (the bar's network icon) before starting."
    }

    Note {
        visible: !Setup.info.online && Setup.info.stick && Setup.info.coreInstall && Setup.deferred > 0
        icon: "wifi_off"
        text: "This computer isn't online. The install doesn't need it; what comes after the first login waits until it is."
    }

    SwitchRow {
        Layout.topMargin: Tokens.spacing.medium
        title: `Erase ${root.d?.model || "the disk"} (${root.d?.size ?? ""})`
        subtitle: `Everything on ${Setup.disk} is deleted for good: ${root.d?.contents ?? ""}.`
        checked: Setup.agreed
        onToggled: checked => Setup.agreed = checked
    }
}
