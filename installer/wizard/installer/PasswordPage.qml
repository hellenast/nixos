import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services

// The account's password, and the administrator's when it's another.
Page {
    title: "Your password"
    subtitle: `For ${Setup.username}: at the login screen, and whenever something asks for permission. Typed with the keyboard picked before (${Setup.keyboard.name}).`

    StyledTextField {
        Layout.fillWidth: true
        placeholderText: "Password"
        leadingIcon: "key"
        echoMode: TextInput.Password
        text: Setup.password
        onTextEdited: Setup.password = text
    }

    StyledTextField {
        Layout.fillWidth: true
        placeholderText: "The password again"
        leadingIcon: "key"
        echoMode: TextInput.Password
        text: Setup.passwordAgain
        onTextEdited: Setup.passwordAgain = text
    }

    SwitchRow {
        Layout.topMargin: Tokens.spacing.medium
        title: "Another password for the administrator (root)"
        subtitle: "Off, root has the same password as you."
        checked: Setup.ownRootPassword
        onToggled: checked => Setup.ownRootPassword = checked
    }

    StyledTextField {
        Layout.fillWidth: true
        visible: Setup.ownRootPassword
        placeholderText: "Administrator's password"
        leadingIcon: "admin_panel_settings"
        echoMode: TextInput.Password
        text: Setup.rootPassword
        onTextEdited: Setup.rootPassword = text
    }

    StyledTextField {
        Layout.fillWidth: true
        visible: Setup.ownRootPassword
        placeholderText: "The administrator's password again"
        leadingIcon: "admin_panel_settings"
        echoMode: TextInput.Password
        text: Setup.rootPasswordAgain
        onTextEdited: Setup.rootPasswordAgain = text
    }
}
