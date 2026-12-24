pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Who uses this machine (name, time zone, language, the SSH keys let in),
// read and changed through `succubi-settings` (modules/system/settings.nix
// in ~/.succubi-os), which checks each value and saves it in ~/.succubi-os. Nothing
// here knows the rules: a value the command refuses comes back as its own
// words. What's saved reaches the machine at the next deploy; `pending`
// is what's waiting for one.
Singleton {
    id: root

    // The command has answered. Not on a machine whose ~/.succubi-os has no
    // user.json.
    property bool loaded: false
    property string host: ""
    // user.json's settings as saved, and as the running system was built
    // with (null on a system from before the command).
    property var saved: ({})
    property var applied: null
    // The settings this machine's variables.nix sets itself: not for
    // changing here.
    property list<string> overridden: []
    // Saved, and not what the system was built with.
    property list<string> pending: []
    readonly property bool busy: changeProc.running

    // The changes asked for while one was being made.
    property var queue: []
    property var current: null

    function reload(): void {
        if (stateProc.running)
            again = true;
        else
            stateProc.running = true;
    }

    // A reload asked for while one was running: what it read may be from
    // before the change.
    property bool again: false

    // change(["timezone", "Europe/Lisbon"], (ok, why) => ...): one of the
    // command's changes. `why` is what it said when it refused.
    function change(args: var, callback: var): void {
        queue.push({
            args: args,
            callback: callback
        });
        next();
    }

    function next(): void {
        if (changeProc.running || queue.length === 0)
            return;
        current = queue.shift();
        changeProc.command = ["succubi-settings", ...current.args];
        changeProc.running = true;
    }

    // "Close to it: Europe/Lisbon" and "succubi-settings: 'Lisbon' isn't a
    // time zone (`succubi-settings timezones` lists them)." as one line
    // for under a field: "'Lisbon' isn't a time zone. Close to it:
    // Europe/Lisbon".
    function reason(error: string): string {
        const lines = error.trim().split("\n").filter(line => line);
        if (lines.length === 0)
            return "It couldn't be saved";
        const close = lines.find(line => line.startsWith("Close to it: ")) ?? "";
        let why = lines[lines.length - 1].replace(/^succubi-settings: /, "").replace(/ \(.*\)\.?$/, "").replace(/\.$/, "");
        why = why.charAt(0).toUpperCase() + why.slice(1);
        return close ? `${why}. ${close}` : why;
    }

    Process {
        id: changeProc

        stdout: StdioCollector {}
        stderr: StdioCollector {
            id: changeError
        }

        onExited: code => {
            Qt.callLater(() => {
                const job = root.current;
                root.current = null;
                try {
                    if (job?.callback)
                        job.callback(code === 0, code === 0 ? "" : root.reason(changeError.text ?? ""));
                } catch (e) {
                    // The field that asked is gone: its page was closed.
                }
                root.reload();
                root.next();
            });
        }
    }

    Process {
        id: stateProc

        command: ["succubi-settings", "show", "--json"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const data = JSON.parse(text);
                    root.host = data.host ?? "";
                    // Only what changed: a list set again, though the
                    // same, has its rows made again.
                    for (const name of ["saved", "applied", "overridden", "pending"]) {
                        if (JSON.stringify(root[name]) !== JSON.stringify(data[name] ?? null))
                            root[name] = data[name] ?? null;
                    }
                    root.loaded = true;
                } catch (e) {
                    root.loaded = false;
                }
            }
        }
        onExited: {
            if (root.again) {
                root.again = false;
                Qt.callLater(root.reload);
            }
        }
    }
}
