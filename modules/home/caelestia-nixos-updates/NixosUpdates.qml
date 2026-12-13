pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The commits in ~/nixos this machine hasn't deployed yet, as counted by the
// nixos-updates user service (modules/system/nix.nix in ~/nixos), the
// wallpaper changes waiting on Proton Drive (wallpapers-sync --check), and
// whether deploy-from-bar is deploying them right now. check() counts
// again now, fetching from GitHub, instead of waiting for the timer.
Singleton {
    id: root

    property int count: 0
    property list<string> commits: []
    property bool deploying: false
    // The running system was built with uncommitted changes.
    property bool dirty: false
    // Wallpapers new, changed and deleted on Proton Drive, not here yet.
    property list<string> wallpapersAdded: []
    property list<string> wallpapersChanged: []
    property list<string> wallpapersRemoved: []
    readonly property int wallpaperChanges: wallpapersAdded.length + wallpapersChanged.length + wallpapersRemoved.length
    // Anything for the Deploy button to do.
    readonly property int pending: count + wallpaperChanges
    readonly property bool checking: checkProc.running

    // git pull + deploy; the password is asked by polkit's dialog.
    function deploy(): void {
        if (!deploying)
            Quickshell.execDetached(["deploy-from-bar"]);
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

        command: ["systemctl", "--user", "start", "nixos-updates.service"]
    }

    FileView {
        path: `${Quickshell.env("XDG_STATE_HOME") || `${Quickshell.env("HOME")}/.local/state`}/nixos-updates/status.json`
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try {
                const data = JSON.parse(text());
                root.count = data.count ?? 0;
                root.commits = data.commits ?? [];
                root.deploying = data.deploying ?? false;
                root.dirty = data.dirty ?? false;
                root.wallpapersAdded = data.wallpapers?.added ?? [];
                root.wallpapersChanged = data.wallpapers?.changed ?? [];
                root.wallpapersRemoved = data.wallpapers?.removed ?? [];
            } catch (e) {
                // Caught mid-write: the next change reloads it.
            }
        }
        onLoadFailed: {
            root.count = 0;
            root.commits = [];
            root.deploying = false;
            root.dirty = false;
            root.wallpapersAdded = [];
            root.wallpapersChanged = [];
            root.wallpapersRemoved = [];
        }
    }
}
