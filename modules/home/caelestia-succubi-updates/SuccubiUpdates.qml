pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The commits in ~/succubi-os this machine hasn't deployed yet, as counted by the
// succubi-updates user service (modules/system/nix.nix in ~/succubi-os), the
// wallpaper changes waiting on Proton Drive (drive-sync --check), and
// whether deploy-from-bar is deploying them right now. check() counts
// again now, fetching from GitHub, instead of waiting for the timer.
Singleton {
    id: root

    property int count: 0
    property list<string> commits: []
    // deploy-from-bar is running, as the status file says.
    property bool deployingFile: false
    // Deploy was just clicked and the status file doesn't say so yet. The
    // button reacts at once instead of waiting for the script to start and
    // write it; cleared when the file confirms, or after requestTimeout if
    // it never does (the script failed to start).
    property bool requested: false
    readonly property bool deploying: deployingFile || requested
    // The running system was built with uncommitted changes.
    property bool dirty: false
    // Why the count can't be trusted, as succubi-updates says: "no-repo"
    // (~/succubi-os isn't a git checkout, and GitHub couldn't be reached to
    // make it one), "offline" (counted against the last fetch), or "".
    property string problem: ""
    // Files new, changed and deleted on Proton Drive (Wallpapers), not here
    // yet, as "folder/name".
    property list<string> driveAdded: []
    property list<string> driveChanged: []
    property list<string> driveRemoved: []
    readonly property int driveChanges: driveAdded.length + driveChanged.length + driveRemoved.length
    // A machine just installed: the modules its first deploy still has to
    // bring (installer/first-boot.nix in ~/succubi-os). 0 ever after.
    property int setup: 0
    // Anything for the Deploy button to do.
    readonly property int pending: count + driveChanges + (setup > 0 ? 1 : 0)
    readonly property bool checking: checkProc.running
    // How far the deploy that's running has got, as `deploy` writes it
    // when the bar started it (progress.json, next to status.json): its
    // step ("preparing": working out what's needed; "fetching":
    // downloading and building; "switching"; "finishing": what comes
    // after the switch), and while fetching, how many packages have
    // started, of how many Nix said there would be, the last one's name,
    // and the size of the download as Nix gave it ("1.5 GiB"). All empty
    // with no deploy running, or one started in a terminal.
    property string step: ""
    property int fetched: 0
    property int toFetch: 0
    property string fetching: ""
    property string download: ""
    // The same as a share, 0 to 1, or -1 when there's none to show.
    readonly property real progress: {
        if (!deploying)
            return -1;
        if (step === "fetching" && toFetch > 0)
            return Math.min(1, fetched / toFetch);
        return step === "switching" || step === "finishing" ? 1 : -1;
    }
    // And in words, for the popout and the settings window's page.
    readonly property string progressText: {
        if (!deploying)
            return "";
        if (step === "preparing")
            return "Working out what's needed...";
        if (step === "fetching" && toFetch > 0)
            return `${Math.min(fetched, toFetch)} of ${toFetch} packages` + (download ? `, ${download} to download in all` : "");
        if (step === "switching")
            return "Switching to the new system...";
        if (step === "finishing")
            return "Finishing up...";
        return "";
    }

    // When the last Check now finished, and whether it failed (the service
    // itself, not GitHub: that's `problem`). A check that finds nothing new
    // changes nothing else on screen, and without this one looked like a
    // button that does nothing. null before the first.
    property var lastChecked: null
    property bool checkFailed: false

    // git pull + deploy; the password is asked by polkit's dialog. With
    // rebuild, also when no commit is waiting: a setting saved in ~/succubi-os
    // (the settings window's This computer page) is no commit.
    function deploy(rebuild = false): void {
        if (deploying)
            return;
        requested = true;
        requestTimeout.restart();
        // With the install's last step still to do, that's what Deploy does.
        Quickshell.execDetached(setup > 0 ? ["deploy-from-bar", "--setup"] : rebuild ? ["deploy-from-bar", "--rebuild"] : ["deploy-from-bar"]);
    }

    Timer {
        id: requestTimeout

        interval: 15000
        onTriggered: root.requested = false
    }

    function check(): void {
        if (!checkProc.running)
            checkProc.running = true;
    }

    // The same user service the timer starts. `start` waits for a oneshot
    // service to finish, so `checking` lasts as long as the check does; the
    // new count arrives through status.json, below.
    Process {
        id: checkProc

        command: ["systemctl", "--user", "start", "succubi-updates.service"]

        onExited: exitCode => {
            root.lastChecked = new Date();
            root.checkFailed = exitCode !== 0;
        }
    }

    FileView {
        path: `${Quickshell.env("XDG_STATE_HOME") || `${Quickshell.env("HOME")}/.local/state`}/succubi-updates/status.json`
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try {
                const data = JSON.parse(text());
                root.count = data.count ?? 0;
                root.commits = data.commits ?? [];
                root.deployingFile = data.deploying ?? false;
                if (root.deployingFile)
                    root.requested = false;
                root.dirty = data.dirty ?? false;
                root.problem = data.problem ?? "";
                root.driveAdded = data.drive?.added ?? [];
                root.driveChanged = data.drive?.changed ?? [];
                root.driveRemoved = data.drive?.removed ?? [];
                root.setup = data.setup ?? 0;
            } catch (e) {
                // Caught mid-write: the next change reloads it.
            }
            // A deploy starting or ending: its progress file is read
            // again too, in case it wasn't there to watch until now.
            progressFile.reload();
        }
        onLoadFailed: {
            root.count = 0;
            root.commits = [];
            root.deployingFile = false;
            root.dirty = false;
            root.problem = "";
            root.driveAdded = [];
            root.driveChanged = [];
            root.driveRemoved = [];
            root.setup = 0;
        }
    }

    FileView {
        id: progressFile

        function clear(): void {
            root.step = "";
            root.fetched = 0;
            root.toFetch = 0;
            root.fetching = "";
            root.download = "";
        }

        path: `${Quickshell.env("XDG_STATE_HOME") || `${Quickshell.env("HOME")}/.local/state`}/succubi-updates/progress.json`
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try {
                const data = JSON.parse(text());
                root.step = data.step ?? "";
                root.fetched = data.done ?? 0;
                root.toFetch = data.total ?? 0;
                root.fetching = data.current ?? "";
                root.download = data.download ?? "";
            } catch (e) {
                // Caught mid-write: the next change reloads it.
            }
        }
        onLoadFailed: clear()
    }
}
