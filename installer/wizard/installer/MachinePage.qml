pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services

// Which machine of the config repo this one is: each has its own settings
// in hosts/. Or a new one, which starts as a copy of the closest. Without
// a config repo (most installs), only the new machine's name is asked.
Page {
    id: root

    readonly property var hw: Setup.info.hardware

    title: Setup.firstMachine ? "Name this computer" : "Which machine is this?"
    subtitle: `This computer: ${hw.laptop ? "a laptop" : "a desktop"}${hw.maker ? ` by ${hw.maker}` : ""}, ${hw.cpu || "unknown"} processor, ${hw.gpus.length > 0 ? `${hw.gpus.join(" + ")} graphics` : "no graphics card recognised"}, ${Math.round(Setup.info.ramMib / 1024)} GB of memory.`

    Repeater {
        model: Setup.info.hosts

        Choice {
            required property var modelData

            icon: modelData.isLaptop ? "laptop_chromebook" : "desktop_windows"
            title: modelData.name + (modelData.name === Setup.info.suggestedHost && modelData.score > 0 ? "  ·  closest to this computer" : "")
            subtitle: modelData.description
            selected: Setup.host === modelData.name
            onClicked: Setup.pickHost(modelData.name)
        }
    }

    SwitchRow {
        Layout.topMargin: Tokens.spacing.medium
        visible: !Setup.firstMachine
        title: "It's a new machine"
        subtitle: `Not one of those: it gets a name of its own and starts with ${Setup.host}'s settings, with this computer's processor and graphics in place of that one's.`
        checked: Setup.newMachine
        onToggled: checked => {
            Setup.newMachine = checked;
            Setup.pickHost(Setup.host);
        }
    }

    StyledTextField {
        Layout.fillWidth: true
        visible: Setup.newMachine
        placeholderText: Setup.firstMachine ? "This computer's name" : "The new machine's name"
        supportingText: "Lowercase letters, digits and hyphens: it's the name it has on the network."
        leadingIcon: "badge"
        text: Setup.newName
        onTextEdited: Setup.newName = text
    }

    SwitchRow {
        title: "It's a laptop"
        subtitle: "Battery, lid and touchpad settings."
        checked: Setup.laptop
        onToggled: checked => Setup.laptop = checked
    }

    Note {
        visible: !Setup.info.uefi
        error: true
        icon: "warning"
        text: "The stick was started in legacy BIOS mode, and this system only installs in UEFI mode. Restart and pick the stick's UEFI entry in the boot menu."
    }
}
