pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services

// The window's content: the welcome, then the pages of questions with the
// list of them on the left and Back/Next under them, then the install
// itself (ProgressPage).
Item {
    id: root

    signal close

    property int page

    // The pages, in order: what the list calls each, and what's still
    // wrong with its answers (Next waits for it to be nothing).
    readonly property list<var> pages: [
        { label: "Machine", icon: "computer", problem: Setup.machineProblem },
        { label: "You", icon: "person", problem: Setup.userProblem },
        { label: "Keyboard", icon: "keyboard", problem: "" },
        { label: "Disk", icon: "hard_drive", problem: Setup.diskProblem },
        { label: "Modules", icon: "extension", problem: "" },
        { label: "Password", icon: "password", problem: Setup.passwordProblem },
        { label: "Summary", icon: "checklist", problem: "" }
    ]
    readonly property list<Component> pageComponents: [machinePage, userPage, keyboardPage, diskPage, modulesPage, passwordPage, summaryPage]
    readonly property bool last: page === pages.length - 1
    // The first page with something missing: nothing after it opens.
    readonly property int reachable: {
        const first = pages.findIndex(p => p.problem);
        return first < 0 ? pages.length - 1 : first;
    }

    // The window's buttons, for a program instead of a hand: an install
    // driven in a VM with no mouse to click with, and trying a page out
    // (`succubi-installer ipc call installer page 4`). No more than
    // whoever sits at the live session can do anyway.
    IpcHandler {
        target: "installer"

        function start(): void {
            Setup.describe();
        }
        function phase(): string {
            return Setup.phase;
        }
        function page(index: int): void {
            root.page = index;
        }
        function host(name: string): void {
            Setup.pickHost(name);
        }
        // One of Setup's choices, by its name there ("username", "disk").
        function set(name: string, value: string): void {
            Setup[name] = typeof Setup[name] === "boolean" ? value === "true" : value;
        }
        function module(key: string, on: bool): void {
            Setup.setModule(key, on);
        }
        // What's still missing before it can install, or nothing.
        function problem(): string {
            return root.pages.map(p => p.problem).filter(p => p).join(" ");
        }
        function install(): void {
            if (Setup.phase === "questions" && !problem() && Setup.agreed)
                Setup.install();
        }
        function step(): string {
            return Setup.step;
        }
        function resumable(): bool {
            return Setup.resumable;
        }
        function tryAgain(): void {
            if (Setup.phase === "failed" && Setup.resumable)
                Setup.tryAgain();
        }
        // The end of what the script printed.
        function log(lines: int): string {
            return Setup.log.slice(-lines).join("\n");
        }
        function error(): string {
            return Setup.error;
        }
    }

    Component { id: machinePage; MachinePage {} }
    Component { id: userPage; UserPage {} }
    Component { id: keyboardPage; KeyboardPage {} }
    Component { id: diskPage; DiskPage {} }
    Component { id: modulesPage; ModulesPage {} }
    Component { id: passwordPage; PasswordPage {} }
    Component { id: summaryPage; SummaryPage {} }

    Loader {
        anchors.fill: parent
        sourceComponent: {
            if (Setup.phase === "welcome")
                return welcome;
            if (Setup.phase === "loading")
                return loading;
            if (Setup.phase === "questions")
                return questions;
            // The install, running or over; or a look at this machine
            // that failed, which has nothing to show but why.
            return Setup.info ? progress : describeFailed;
        }
    }

    Component {
        id: progress

        ProgressPage {
            onClose: root.close()
        }
    }

    // --- Welcome ---

    Component {
        id: welcome

        Item {
            ColumnLayout {
                anchors.centerIn: parent
                width: Math.min(parent.width - Tokens.padding.extraLarge * 4, 620)
                spacing: Tokens.spacing.large

                Image {
                    Layout.alignment: Qt.AlignHCenter
                    source: Quickshell.iconPath("succubus", "image-missing")
                    sourceSize.width: 112
                    sourceSize.height: 112
                }

                StyledText {
                    Layout.alignment: Qt.AlignHCenter
                    text: "Welcome to SuccubiOS"
                    font: Tokens.font.headline.medium
                }

                StyledText {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    color: Colours.palette.m3onSurfaceVariant
                    font: Tokens.font.body.large
                    text: "This is the system running from the stick: nothing on this computer has been touched. Look around for as long as you like — what you change here is gone at the next start."
                }

                StyledText {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    color: Colours.palette.m3onSurfaceVariant
                    font: Tokens.font.body.medium
                    text: "Installing puts it on this computer's disk, in a few minutes. Nothing is erased before you've seen a summary and agreed to it."
                }

                RowLayout {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.topMargin: Tokens.spacing.large
                    spacing: Tokens.spacing.medium

                    IconTextButton {
                        type: TextButton.Tonal
                        horizontalPadding: Tokens.padding.extraLarge
                        verticalPadding: Tokens.padding.medium
                        font: Tokens.font.body.large
                        icon: "explore"
                        text: "Try it first"
                        onClicked: root.close()
                    }

                    IconTextButton {
                        horizontalPadding: Tokens.padding.extraLarge
                        verticalPadding: Tokens.padding.medium
                        font: Tokens.font.body.large
                        icon: "install_desktop"
                        text: "Install"
                        onClicked: Setup.describe()
                    }
                }

                StyledText {
                    Layout.alignment: Qt.AlignHCenter
                    color: Colours.palette.m3outline
                    text: "This window is in the launcher as “Install SuccubiOS”, for later."
                }
            }
        }
    }

    // --- Looking at the machine ---

    Component {
        id: loading

        Item {
            ColumnLayout {
                anchors.centerIn: parent
                spacing: Tokens.spacing.large

                LoadingIndicator {
                    Layout.alignment: Qt.AlignHCenter
                    implicitSize: 64
                }

                StyledText {
                    Layout.alignment: Qt.AlignHCenter
                    text: "Looking at this computer..."
                    font: Tokens.font.title.medium
                }

                StyledText {
                    Layout.alignment: Qt.AlignHCenter
                    color: Colours.palette.m3onSurfaceVariant
                    text: "Its hardware and disks, and what there is to install. Nothing is changed."
                }
            }
        }
    }

    Component {
        id: describeFailed

        Item {
            ColumnLayout {
                anchors.centerIn: parent
                width: Math.min(parent.width - Tokens.padding.extraLarge * 4, 620)
                spacing: Tokens.spacing.large

                MaterialIcon {
                    Layout.alignment: Qt.AlignHCenter
                    text: "error"
                    fontStyle: Tokens.font.icon.extraLarge
                    color: Colours.palette.m3error
                }

                StyledText {
                    Layout.alignment: Qt.AlignHCenter
                    text: "This computer can't be installed on yet"
                    font: Tokens.font.title.large
                }

                Note {
                    error: true
                    icon: "report"
                    text: Setup.error
                }

                RowLayout {
                    Layout.alignment: Qt.AlignHCenter
                    spacing: Tokens.spacing.medium

                    TextButton {
                        type: TextButton.Tonal
                        text: "Close"
                        onClicked: root.close()
                    }

                    TextButton {
                        text: "Look again"
                        onClicked: Setup.describe()
                    }
                }
            }
        }
    }

    // --- The questions ---

    Component {
        id: questions

        RowLayout {
            spacing: 0

            // The pages, to see where one is and to go back to one.
            StyledRect {
                Layout.fillHeight: true
                implicitWidth: 220
                color: Colours.layer(Colours.palette.m3surfaceContainer, 1)

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: Tokens.padding.large
                    spacing: Tokens.spacing.small

                    RowLayout {
                        Layout.bottomMargin: Tokens.spacing.large
                        spacing: Tokens.spacing.medium

                        Image {
                            source: Quickshell.iconPath("succubus", "image-missing")
                            sourceSize.width: 36
                            sourceSize.height: 36
                        }

                        StyledText {
                            text: "SuccubiOS"
                            font: Tokens.font.title.medium
                        }
                    }

                    Repeater {
                        model: root.pages

                        StyledRect {
                            id: entry

                            required property var modelData
                            required property int index
                            readonly property bool current: index === root.page
                            readonly property bool open: index <= root.reachable

                            Layout.fillWidth: true
                            implicitHeight: entryRow.implicitHeight + Tokens.padding.medium * 2
                            radius: Tokens.rounding.full
                            color: current ? Colours.palette.m3secondaryContainer : "transparent"
                            opacity: open ? 1 : 0.45

                            StateLayer {
                                radius: parent.radius
                                disabled: !entry.open
                                onClicked: root.page = entry.index
                            }

                            RowLayout {
                                id: entryRow

                                anchors.fill: parent
                                anchors.margins: Tokens.padding.medium
                                anchors.leftMargin: Tokens.padding.large
                                spacing: Tokens.spacing.medium

                                MaterialIcon {
                                    text: entry.index < root.page && !entry.modelData.problem ? "check_circle" : entry.modelData.icon
                                    fill: entry.current ? 1 : 0
                                    fontStyle: Tokens.font.icon.medium
                                    color: entry.current ? Colours.palette.m3onSecondaryContainer : Colours.palette.m3onSurfaceVariant
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    text: entry.modelData.label
                                    font: Tokens.font.body.medium
                                    color: entry.current ? Colours.palette.m3onSecondaryContainer : Colours.palette.m3onSurface
                                }
                            }
                        }
                    }

                    Item {
                        Layout.fillHeight: true
                    }

                    StyledText {
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        color: Colours.palette.m3outline
                        text: "Nothing is written to any disk until the summary's last button."
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.margins: Tokens.padding.extraLarge
                spacing: Tokens.spacing.large

                Loader {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    sourceComponent: root.pageComponents[root.page]
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.medium

                    // What's missing on this page, where Next would be
                    // looked for.
                    StyledText {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignRight
                        wrapMode: Text.Wrap
                        text: root.pages[root.page].problem
                        color: Colours.palette.m3error
                    }

                    TextButton {
                        type: TextButton.Tonal
                        horizontalPadding: Tokens.padding.extraLarge
                        text: root.page === 0 ? "Cancel" : "Back"
                        onClicked: {
                            if (root.page === 0)
                                Setup.phase = "welcome";
                            else
                                root.page--;
                        }
                    }

                    TextButton {
                        visible: !root.last
                        horizontalPadding: Tokens.padding.extraLarge
                        disabled: root.pages[root.page].problem.length > 0
                        text: "Next"
                        onClicked: root.page++
                    }

                    // On the last page, the button that erases the disk:
                    // in red, and off until the summary's switch is on.
                    IconTextButton {
                        visible: root.last
                        horizontalPadding: Tokens.padding.extraLarge
                        inactiveColour: Colours.palette.m3error
                        inactiveOnColour: Colours.palette.m3onError
                        disabled: !Setup.agreed
                        icon: "install_desktop"
                        text: "Erase the disk and install"
                        onClicked: Setup.install()
                    }
                }
            }
        }
    }
}
