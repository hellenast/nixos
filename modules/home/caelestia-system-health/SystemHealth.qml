pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The state of this machine's backups, snapshots and drives, as checked by
// the system-health service (modules/system/disk-health.nix in ~/succubi-os),
// which writes it to /run/system-health/status.json. check() checks again
// now; backUp() starts a backup now. polkit lets both start without a
// password (the same file).
Singleton {
    id: root

    // False until the file exists: before the first check after boot, and
    // on a machine that leaves disk-health.nix out. The icon hides then.
    property bool available: false
    // "ok", "warn" or "error": the worst of the items.
    property string level: "ok"
    // [{ name, level ("ok", "warn", "error" or "off"), text }]
    property var items: []
    property bool backingUp: false
    // Backups are set up here, so Back up now can do something.
    property bool canBackUp: false
    readonly property bool checking: checkProc.running

    function check(): void {
        if (!checkProc.running)
            checkProc.running = true;
    }

    function backUp(): void {
        if (!backingUp)
            Quickshell.execDetached(["systemctl", "start", "--no-block", "backup.service"]);
    }

    // `start` waits for the oneshot check to finish, so `checking` lasts as
    // long as it does; the result arrives through status.json, below.
    Process {
        id: checkProc

        command: ["systemctl", "start", "system-health.service"]
    }

    FileView {
        path: "/run/system-health/status.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try {
                const data = JSON.parse(text());
                root.level = data.level ?? "ok";
                root.items = data.items ?? [];
                root.backingUp = data.backingUp ?? false;
                root.canBackUp = data.canBackUp ?? false;
                root.available = true;
            } catch (e) {
                // Caught mid-write: the next change reloads it.
            }
        }
        onLoadFailed: root.available = false
    }
}
