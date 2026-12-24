pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services

// The disk the system goes on, all of it, and the passphrase it's
// encrypted with.
Page {
    title: "Which disk?"
    subtitle: "The whole disk is erased and encrypted: every system and file on it is gone. Installing next to another system on the same disk isn't possible."

    Repeater {
        model: Setup.info.disks

        Choice {
            required property var modelData

            icon: modelData.removable ? "usb" : "hard_drive"
            title: `${modelData.model || "Disk"} · ${modelData.size}`
            subtitle: `${modelData.device} (${modelData.transport || "disk"}). On it now: ${modelData.contents}.`
            warning: {
                if (modelData.holdsConfig)
                    return "This is the stick the installer runs from.";
                const notes = [];
                if (modelData.health === "FAILED")
                    notes.push("The disk reports that it's failing (SMART): what's put on it may be lost.");
                if (modelData.bytes < 64 * 1024 ** 3)
                    notes.push("Under 64 GB: the system alone takes tens of GB.");
                if (modelData.removable)
                    notes.push("A removable disk.");
                return notes.join(" ");
            }
            disabled: modelData.holdsConfig
            selected: Setup.disk === modelData.device
            onClicked: Setup.disk = modelData.device
        }
    }

    Note {
        visible: Setup.info.disks.length === 0
        error: true
        icon: "warning"
        text: "No disk found to install on."
    }

    StyledText {
        Layout.topMargin: Tokens.spacing.medium
        text: "Disk passphrase"
        font: Tokens.font.title.small
    }

    StyledText {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        color: Colours.palette.m3onSurfaceVariant
        text: "Asked every time the computer starts, before anything else. Without it nothing on the disk can be read, by anyone: there's no way to recover it."
    }

    StyledTextField {
        Layout.fillWidth: true
        placeholderText: "Passphrase (8 characters or more)"
        leadingIcon: "lock"
        echoMode: TextInput.Password
        text: Setup.passphrase
        onTextEdited: Setup.passphrase = text
    }

    StyledTextField {
        Layout.fillWidth: true
        placeholderText: "The passphrase again"
        leadingIcon: "lock"
        echoMode: TextInput.Password
        text: Setup.passphraseAgain
        onTextEdited: Setup.passphraseAgain = text
    }
}
