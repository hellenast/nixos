pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services

// The keyboard's layout. Picking one switches this session to it at once,
// so it can be tried here, and the passwords further on are typed with it.
Page {
    title: "Which keyboard?"
    subtitle: "Picking one switches to it right away: try it in the box."

    StyledTextField {
        Layout.fillWidth: true
        placeholderText: "Type here to try it: ç ã é @ \" ' / ?"
        leadingIcon: "keyboard"
    }

    Repeater {
        model: Setup.keyboards

        Choice {
            required property var modelData

            title: modelData.name
            subtitle: [modelData.layout, modelData.variant, modelData.model].filter(s => s).join(" · ")
            selected: Setup.keyboard.name === modelData.name
            onClicked: Setup.pickKeyboard(modelData)
        }
    }

    Note {
        text: "Another layout can be set after the install, in the settings window (keyboard)."
    }
}
