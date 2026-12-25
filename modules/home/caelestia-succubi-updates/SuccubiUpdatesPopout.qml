import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services

// Shown on hover over the bar's count: the newest commits not deployed here,
// the wallpaper changes waiting on Proton Drive, or that there are none, and
// buttons to check now and to pull and deploy them (enabled only when
// there's something to deploy; with only Drive changes, Deploy just brings
// those down).
ColumnLayout {
    spacing: Tokens.spacing.small

    StyledText {
        text: {
            if (SuccubiUpdates.setup > 0)
                return SuccubiUpdates.deploying ? "Finishing the install..." : "The install isn't finished";
            if (SuccubiUpdates.deploying)
                return "Deploying...";
            if (SuccubiUpdates.pending === 0)
                return SuccubiUpdates.problem === "no-repo" ? "Can't check for updates"
                    : SuccubiUpdates.problem === "offline" ? "Couldn't reach GitHub" : "Up to date!";
            if (SuccubiUpdates.count === 0)
                return "No commits to deploy";
            return SuccubiUpdates.count === 1 ? "1 commit not deployed here" : `${SuccubiUpdates.count} commits not deployed here`;
        }
        font: Tokens.font.body.medium
    }

    // A machine just installed, before its first deploy is done.
    StyledText {
        Layout.maximumWidth: 420
        visible: SuccubiUpdates.setup > 0
        wrapMode: Text.Wrap
        text: SuccubiUpdates.deploying
            ? `Downloading the rest of this machine: ${SuccubiUpdates.setup} modules beyond the core. A notification says when it's done.`
            : `${SuccubiUpdates.setup} of this machine's modules are still to be downloaded. It starts by itself once online; Deploy starts it now.`
        color: Colours.palette.m3onSurfaceVariant
    }

    // How far the deploy has got: a bar, the count of packages, and the
    // one it's on.
    StyledProgressBar {
        Layout.fillWidth: true
        Layout.topMargin: Tokens.spacing.extraSmall
        Layout.preferredHeight: 6
        visible: SuccubiUpdates.progress >= 0
        value: Math.max(0, SuccubiUpdates.progress)
    }

    StyledText {
        Layout.maximumWidth: 420
        visible: text !== ""
        wrapMode: Text.Wrap
        text: SuccubiUpdates.progressText
        color: Colours.palette.m3onSurfaceVariant
    }

    StyledText {
        Layout.maximumWidth: 420
        visible: SuccubiUpdates.deploying && SuccubiUpdates.step === "fetching" && SuccubiUpdates.fetching !== ""
        elide: Text.ElideMiddle
        text: `Now: ${SuccubiUpdates.fetching}`
        color: Colours.palette.m3onSurfaceVariant
    }

    // Why the count above may be wrong. "no-repo" lasts until the first
    // check that reaches GitHub, which makes ~/succubi-os a git checkout.
    StyledText {
        Layout.maximumWidth: 420
        visible: SuccubiUpdates.problem !== "" && SuccubiUpdates.setup === 0 && !SuccubiUpdates.deploying
        wrapMode: Text.Wrap
        text: SuccubiUpdates.problem === "no-repo"
            ? "~/succubi-os isn't a git checkout yet, and GitHub couldn't be reached to make it one. Check now tries again."
            : "Counted against the last check that reached GitHub. Check now tries again."
        color: Colours.palette.m3onSurfaceVariant
    }

    Repeater {
        model: SuccubiUpdates.commits

        StyledText {
            required property string modelData

            Layout.maximumWidth: 420
            text: modelData
            elide: Text.ElideRight
            color: Colours.palette.m3onSurfaceVariant
        }
    }

    StyledText {
        visible: SuccubiUpdates.count > SuccubiUpdates.commits.length
        text: `and ${SuccubiUpdates.count - SuccubiUpdates.commits.length} more`
        color: Colours.palette.m3onSurfaceVariant
    }

    // Drive changes, a line per folder: "Wallpapers on Proton Drive: 2 new, 1 removed".
    Repeater {
        model: {
            const folders = {};
            const count = (list, kind) => list.forEach(entry => {
                const folder = entry.split("/")[0];
                folders[folder] = folders[folder] ?? { new: 0, changed: 0, removed: 0 };
                folders[folder][kind]++;
            });
            count(SuccubiUpdates.driveAdded, "new");
            count(SuccubiUpdates.driveChanged, "changed");
            count(SuccubiUpdates.driveRemoved, "removed");
            return Object.keys(folders).map(folder => {
                const n = folders[folder];
                const parts = ["new", "changed", "removed"].filter(k => n[k] > 0).map(k => `${n[k]} ${k}`);
                return `${folder} on Proton Drive: ${parts.join(", ")}`;
            });
        }

        StyledText {
            required property string modelData

            Layout.maximumWidth: 420
            wrapMode: Text.Wrap
            text: modelData
            color: Colours.palette.m3onSurfaceVariant
        }
    }

    // What the last Check now found: "Up to date!" reads the same before
    // and after a check that finds nothing new.
    StyledText {
        Layout.maximumWidth: 420
        visible: SuccubiUpdates.lastChecked !== null && !SuccubiUpdates.checking
        wrapMode: Text.Wrap
        text: SuccubiUpdates.checkFailed
            ? "The check failed: journalctl --user -u succubi-updates says why."
            : SuccubiUpdates.lastChecked ? `Checked at ${Qt.formatTime(SuccubiUpdates.lastChecked, Qt.locale().timeFormat(Locale.ShortFormat))}` : ""
        color: SuccubiUpdates.checkFailed ? Colours.palette.m3error : Colours.palette.m3onSurfaceVariant
    }

    StyledText {
        visible: SuccubiUpdates.dirty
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
            disabled: SuccubiUpdates.checking || SuccubiUpdates.deploying
            text: SuccubiUpdates.checking ? "Checking..." : "Check now"
            icon: "refresh"

            onClicked: SuccubiUpdates.check()
        }

        // git pull + deploy (deploy-from-bar, polkit asks for the password).
        IconTextButton {
            Layout.fillWidth: true
            inactiveColour: Colours.palette.m3primary
            inactiveOnColour: Colours.palette.m3onPrimary
            verticalPadding: Tokens.padding.extraSmall
            disabled: SuccubiUpdates.pending === 0 || SuccubiUpdates.checking || SuccubiUpdates.deploying
            text: SuccubiUpdates.deploying ? "Deploying..." : "Deploy"
            icon: "system_update_alt"

            onClicked: SuccubiUpdates.deploy()
        }
    }
}
