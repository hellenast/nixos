pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import qs.components
import qs.components.containers
import qs.components.controls
import qs.services

// The install: the step it's on and how far along, then that it's done
// (restart) or why it stopped (what it printed, and a way back).
Item {
    id: root

    signal close

    property bool showLog

    readonly property bool running: Setup.phase === "installing"
    readonly property bool done: Setup.phase === "done"
    // Packages on the new disk against how many there'll be, once both
    // are known: only during the step that copies them.
    readonly property real fraction: Setup.total > 0 ? Math.min(1, Setup.copied / Setup.total) : 0

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Tokens.padding.extraLarge * 2
        spacing: Tokens.spacing.large

        Item {
            Layout.fillHeight: true
            visible: !root.showLog
        }

        LoadingIndicator {
            Layout.alignment: Qt.AlignHCenter
            visible: root.running
            implicitSize: 72
        }

        MaterialIcon {
            Layout.alignment: Qt.AlignHCenter
            visible: !root.running
            text: root.done ? "check_circle" : "error"
            fontStyle: Tokens.font.icon.extraLarge
            color: root.done ? Colours.palette.m3primary : Colours.palette.m3error
        }

        StyledText {
            Layout.alignment: Qt.AlignHCenter
            text: root.running ? "Putting SuccubiOS on this computer" : root.done ? "SuccubiOS is installed" : "The install stopped"
            font: Tokens.font.headline.medium
        }

        StyledText {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            font: Tokens.font.body.large
            color: Colours.palette.m3onSurfaceVariant
            text: {
                if (root.running)
                    return Setup.step;
                if (root.done)
                    return Setup.deferred > 0 && Setup.info.coreInstall ? `Restart and take the stick out. After you log in, the rest (${Setup.deferred} ${Setup.deferred === 1 ? "module" : "modules"}) downloads by itself once the computer is online: the bar's update icon shows it.` : "Restart and take the stick out.";
                return `It stopped at “${Setup.step}”.`;
            }
        }

        StyledProgressBar {
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: Math.min(root.width - Tokens.padding.extraLarge * 4, 560)
            implicitHeight: 6
            visible: root.running
            indeterminate: root.fraction === 0
            value: root.fraction
        }

        StyledText {
            Layout.alignment: Qt.AlignHCenter
            Layout.maximumWidth: root.width - Tokens.padding.extraLarge * 4
            visible: root.running
            elide: Text.ElideMiddle
            color: Colours.palette.m3outline
            text: root.fraction > 0 ? `${Math.round(root.fraction * 100)}% · ${Setup.detail}` : Setup.detail
        }

        Note {
            Layout.alignment: Qt.AlignHCenter
            Layout.maximumWidth: 720
            visible: Setup.phase === "failed"
            error: true
            icon: "report"
            text: Setup.error
        }

        // What it warned of along the way, once it's over: a list that
        // scrolls, since however many there are, the buttons under it
        // have to stay in the window.
        StyledListView {
            id: warningsView

            Layout.alignment: Qt.AlignHCenter
            Layout.fillWidth: true
            Layout.maximumWidth: 720
            Layout.preferredHeight: Math.min(contentHeight, 190)
            visible: root.done && !root.showLog && count > 0
            clip: true
            spacing: Tokens.spacing.medium
            model: root.done ? Setup.warnings : []
            boundsBehavior: Flickable.StopAtBounds

            StyledScrollBar.vertical: StyledScrollBar {
                flickable: warningsView
            }

            delegate: Note {
                required property string modelData

                width: warningsView.width
                icon: "warning"
                text: modelData
            }
        }

        // What the script printed: the end of it.
        StyledRect {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.showLog
            radius: Tokens.rounding.medium
            color: Colours.layer(Colours.palette.m3surfaceContainer, 1)

            StyledListView {
                id: logView

                anchors.fill: parent
                anchors.margins: Tokens.padding.medium
                clip: true
                model: Setup.log
                boundsBehavior: Flickable.StopAtBounds
                onCountChanged: positionViewAtEnd()

                StyledScrollBar.vertical: StyledScrollBar {
                    flickable: logView
                }

                delegate: StyledText {
                    required property string modelData

                    width: logView.width
                    text: modelData
                    font: Tokens.font.mono.medium
                    wrapMode: Text.WrapAnywhere
                    color: modelData.startsWith("!!") ? Colours.palette.m3error : modelData.startsWith("==>") ? Colours.palette.m3primary : Colours.palette.m3onSurfaceVariant
                }
            }
        }

        Item {
            Layout.fillHeight: true
            visible: !root.showLog
        }

        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            spacing: Tokens.spacing.medium

            TextButton {
                type: TextButton.Tonal
                text: root.showLog ? "Hide the details" : "Show the details"
                onClicked: root.showLog = !root.showLog
            }

            // Carries on from where it stopped: nothing is erased or
            // asked again, and what was copied is kept.
            IconTextButton {
                visible: Setup.phase === "failed" && Setup.resumable
                icon: "refresh"
                text: "Try again"
                onClicked: Setup.tryAgain()
            }

            TextButton {
                visible: Setup.phase === "failed"
                type: TextButton.Tonal
                text: "Back to the answers"
                onClicked: Setup.phase = "questions"
            }

            TextButton {
                visible: root.done
                type: TextButton.Tonal
                text: "Keep looking around"
                onClicked: root.close()
            }

            IconTextButton {
                visible: root.done
                icon: "restart_alt"
                text: "Restart now"
                onClicked: Setup.reboot()
            }
        }
    }
}
