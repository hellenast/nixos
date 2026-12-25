import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services

// Who the machine is for: the account, the clock and the language. The
// language is shown and not for changing: only English (United States) is
// supported so far (a machine whose config says another keeps it).
Page {
    id: root

    // "Português (Brasil) · pt_BR" for "pt_BR.UTF-8".
    function language(code: string): string {
        const short = code.replace(/\..*$/, "");
        const l = Qt.locale(short);
        if (!l || l.name === "C" || !l.nativeLanguageName)
            return short;
        return `${l.nativeLanguageName.charAt(0).toUpperCase()}${l.nativeLanguageName.slice(1)} (${l.nativeTerritoryName}) · ${short}`;
    }

    title: "Who is it for?"
    subtitle: Setup.host ? "The account you'll log in with. The config's own are filled in: change them if this machine is someone else's." : "The account you'll log in with."

    StyledTextField {
        Layout.fillWidth: true
        placeholderText: "Username"
        supportingText: "Lowercase, no spaces: it names your home folder."
        leadingIcon: "alternate_email"
        text: Setup.username
        onTextEdited: Setup.username = text
    }

    StyledTextField {
        Layout.fillWidth: true
        placeholderText: "Name"
        supportingText: "As the login screen shows it."
        leadingIcon: "person"
        text: Setup.fullName
        onTextEdited: Setup.fullName = text
    }

    Picker {
        Layout.fillWidth: true
        Layout.topMargin: Tokens.spacing.small
        label: "Time zone (type a city to search)"
        icon: "schedule"
        options: Setup.info.timeZones
        value: Setup.timeZone
        display: zone => zone.replace(/_/g, " ")
        onPicked: zone => Setup.timeZone = zone
    }

    Picker {
        Layout.fillWidth: true
        label: "Language"
        icon: "translate"
        disabled: true
        options: Setup.info.locales
        value: Setup.locale
        display: root.language
    }

    Note {
        icon: "warning"
        text: "Only English (United States) is supported at the moment."
    }

    SwitchRow {
        visible: (Setup.hostInfo?.sshAuthorizedKeys.length ?? 0) > 0
        title: "Allow remote access (SSH)"
        subtitle: `The ${Setup.hostInfo?.sshAuthorizedKeys.length === 1 ? "key" : `${Setup.hostInfo?.sshAuthorizedKeys.length} keys`} the config lists can log in over the network, without a password. Leave it off on a machine that isn't yours.`
        checked: Setup.ssh
        onToggled: checked => Setup.ssh = checked
    }
}
