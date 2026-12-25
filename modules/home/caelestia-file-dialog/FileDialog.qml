pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Caelestia.I18n
import qs.utils

// The shell's file dialog (the profile picture, a wallpaper from a file),
// in place of the one the shell comes with: this one opens the system's
// file picker, the same one every app opens (the portal's, a GTK dialog
// that looks like Thunar), where the shell's own was a file browser of
// its own. To what uses it, it's the same: the properties, open(), and
// accepted(path) or rejected.
//
// zenity only asks for the picker: GDK_DEBUG=portals has GTK ask the
// portal for it, as an app in a sandbox does, and print the file picked.
// modules/home/caelestia.nix puts zenity's path in.
Process {
    id: root

    // The folder it opens in, a name at a time, as the shell's own had it:
    // "Home" first is the home folder.
    property list<string> cwd: ["Home"]
    property string filterLabel: Tr.tr("All files")
    // The extensions shown ("png"), or "*" for every file.
    property list<string> filters: ["*"]
    property string title: Tr.tr("Select a file")

    readonly property string folder: cwd[0] === "Home" ? [Paths.home].concat(cwd.slice(1)).join("/") : cwd.join("/")
    // "*.png *.PNG": a camera's .JPG is a picture too.
    readonly property string patterns: filters.includes("*") ? "*" : filters.map(f => `*.${f.toLowerCase()} *.${f.toUpperCase()}`).join(" ")

    signal accepted(path: string)
    signal rejected

    // One picker at a time: asked again, the one that's open stays.
    function open(): void {
        running = true;
    }

    function close(): void {
        running = false;
    }

    command: ["@zenity@", "--file-selection", "--title", title, "--filename", `${folder}/`, "--file-filter", `${filterLabel} | ${patterns}`]
    environment: ({
            GDK_DEBUG: "portals"
        })
    stdout: StdioCollector {
        id: picked
    }
    // Cancelled, closed or failed: nothing printed, or not a 0.
    onExited: code => {
        const path = picked.text.trim();
        if (code === 0 && path)
            accepted(path);
        else
            rejected();
    }
}
