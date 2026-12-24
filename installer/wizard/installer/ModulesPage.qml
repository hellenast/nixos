pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services

// What gets installed beyond the desktop itself: the OS's modules, each
// one a program or a feature, grouped as modules/default.nix groups them.
Page {
    id: root

    // The groups, in the catalog's order, each with the modules that can
    // be left out.
    readonly property list<var> groups: {
        const groups = [];
        Setup.info.modules.filter(m => !Setup.forced[m.key]).forEach(m => {
            let group = groups.find(g => g.name === m.group);
            if (!group)
                groups.push(group = { name: m.group, modules: [] });
            group.modules.push(m);
        });
        return groups;
    }

    title: "What to install?"
    subtitle: Setup.info.coreInstall
        ? `The desktop itself is installed now. Of what's switched on here, ${Setup.deferred} ${Setup.deferred === 1 ? "module downloads" : "modules download"} by ${Setup.deferred === 1 ? "itself" : "themselves"} after the first login, once online. Any of it can be changed later in the settings window.`
        : "Any of it can be changed later in the settings window."

    Note {
        visible: Setup.info.lockedModules.length > 0
        icon: "key_off"
        readonly property string names: Setup.info.lockedModules.map(k => k.replace(/\.nix$/, "")).join(", ")

        text: Setup.info.needsAgeKey
            ? `The config's secrets are encrypted for a key that isn't on this stick, so they and what needs them (${names}) are left out. docs/installing.md has how to add them back.`
            : `These need secrets of your own, which a new machine doesn't have yet: ${names}. docs/secrets.md has how to set them up after the install.`
    }

    Repeater {
        model: root.groups

        ColumnLayout {
            id: group

            required property var modelData

            Layout.fillWidth: true
            spacing: Tokens.spacing.small

            StyledText {
                Layout.topMargin: Tokens.spacing.small
                text: group.modelData.name
                font: Tokens.font.title.small
            }

            Repeater {
                model: group.modelData.modules

                SwitchRow {
                    required property var modelData

                    title: modelData.key.replace(/^home\//, "").replace(/\.nix$/, "")
                    subtitle: modelData.description
                    tag: Setup.locked(modelData.key) ? (Setup.info.needsAgeKey ? "needs the key" : "needs secrets") : !modelData.core && Setup.info.coreInstall && Setup.isOn(modelData.key) ? "after the first login" : ""
                    disabled: Setup.locked(modelData.key)
                    checked: Setup.isOn(modelData.key)
                    onToggled: checked => Setup.setModule(modelData.key, checked)
                }
            }
        }
    }
}
