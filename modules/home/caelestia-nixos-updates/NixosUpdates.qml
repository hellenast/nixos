pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The commits in ~/nixos this machine hasn't deployed yet, as counted by the
// nixos-updates user service (modules/system/nix.nix in ~/nixos), and
// whether deploy-from-bar is deploying them right now.
Singleton {
    id: root

    property int count: 0
    property list<string> commits: []
    property bool deploying: false

    // git pull + deploy; the password is asked by polkit's dialog.
    function deploy(): void {
        if (!deploying)
            Quickshell.execDetached(["deploy-from-bar"]);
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
            } catch (e) {
                // Caught mid-write: the next change reloads it.
            }
        }
        onLoadFailed: {
            root.count = 0;
            root.commits = [];
            root.deploying = false;
        }
    }
}
