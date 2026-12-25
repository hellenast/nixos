pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// What the install window knows and does, for its pages: what
// `fresh-install --describe` found here (the machines of a config repo, if
// the stick carries one, the OS's modules, this machine's disks), what's
// been chosen so far, and the install
// itself, which is `fresh-install --answers FILE` with those choices. The
// script is the one place that knows how to install; nothing here does
// more than ask and show.
Singleton {
    id: root

    // The script, as root. Another command in SUCCUBI_INSTALLER_COMMAND
    // stands in for it when the window is tried out on a desktop.
    readonly property list<string> command: (Quickshell.env("SUCCUBI_INSTALLER_COMMAND") || "sudo fresh-install").split(" ")
    // Where the answers go for the script to read: the session's own
    // folder, which is in memory and only this user's. The script deletes
    // the file as soon as it has read it (it holds the passwords).
    readonly property string answersFile: `${Quickshell.env("XDG_RUNTIME_DIR") || "/tmp"}/succubi-install-answers.json`

    // welcome → loading → questions → installing → done, or failed.
    property string phase: "welcome"
    // What --describe printed, parsed (fresh-install.sh's describe).
    property var info: null
    // Why there's nothing to show, when --describe or the install stopped.
    property string error
    property string lastLine

    // --- The choices ---

    // The machine in the config's hosts/ this is, or the one a new machine
    // starts as a copy of. Empty: a new machine with the OS's standard
    // settings, which is all there is when no config repo was found.
    property string host
    property bool newMachine
    property string newName
    property bool laptop

    property string username
    property string fullName
    property string timeZone
    property string locale

    // { name, layout, variant, model, console }
    property var keyboard: keyboards[0]
    property bool ssh: true

    property string disk
    property string passphrase
    property string passphraseAgain

    // Module → whether it's installed, for those that can be left out.
    property var modulesOn: ({})

    property string password
    property string passwordAgain
    property bool ownRootPassword
    property string rootPassword
    property string rootPasswordAgain

    // The summary's switch: that the disk may be erased.
    property bool agreed

    // --- While it installs ---

    // The install stopped after the disk was set up: it can carry on.
    property bool resumable
    property string step
    property string detail
    property list<string> warnings
    property list<string> log
    // Store paths on the new disk so far, and how many there'll be (the
    // live stick says; 0 when unknown).
    property int copied
    property int total

    // No config repo, or one without machines yet: a new one is all
    // there is to set up.
    readonly property bool firstMachine: (info?.hosts.length ?? 0) === 0
    readonly property var hostInfo: info ? (info.hosts.find(h => h.name === host) ?? info.standard) : null
    readonly property var diskInfo: info?.disks.find(d => d.device === disk) ?? null

    // A few common keyboards, each with its console keymap; the machine's
    // own is added in front when it's none of these (pickHost).
    property list<var> keyboards: [
        { name: "English (US)", layout: "us", variant: "", model: "", console: "us" },
        { name: "English (US, international with dead keys)", layout: "us", variant: "intl", model: "", console: "us-acentos" },
        { name: "English (UK)", layout: "gb", variant: "", model: "", console: "uk" },
        { name: "Portuguese (Brazil, ABNT2)", layout: "br", variant: "", model: "abnt2", console: "br-abnt2" },
        { name: "Portuguese (Portugal)", layout: "pt", variant: "", model: "", console: "pt-latin1" },
        { name: "Spanish (Spain)", layout: "es", variant: "", model: "", console: "es" },
        { name: "Spanish (Latin America)", layout: "latam", variant: "", model: "", console: "la-latin1" },
        { name: "French", layout: "fr", variant: "", model: "", console: "fr" },
        { name: "German", layout: "de", variant: "", model: "", console: "de" },
        { name: "Italian", layout: "it", variant: "", model: "", console: "it" }
    ]

    // --- The modules ---

    // Always installed: the required ones, and what they need.
    readonly property var forced: {
        const forced = {};
        const add = key => {
            if (forced[key])
                return;
            forced[key] = true;
            (moduleByKey[key]?.needs ?? []).forEach(add);
        };
        (info?.modules ?? []).filter(m => m.required).forEach(m => add(m.key));
        return forced;
    }
    readonly property var moduleByKey: {
        const byKey = {};
        (info?.modules ?? []).forEach(m => byKey[m.key] = m);
        return byKey;
    }
    // Can't be installed here: the secrets, and what needs them, without
    // the age key they're encrypted for.
    function locked(key: string): bool {
        return (info?.lockedModules ?? []).includes(key);
    }
    function isOn(key: string): bool {
        return !!forced[key] || !!modulesOn[key];
    }
    // Switching one on brings what it needs; switching one off takes what
    // needs it.
    function setModule(key: string, on: bool): void {
        const next = Object.assign({}, modulesOn);
        const change = k => {
            if (forced[k] || locked(k) || !!next[k] === on)
                return;
            next[k] = on;
            if (on)
                (moduleByKey[k]?.needs ?? []).forEach(change);
            else
                info.modules.filter(m => m.needs.includes(k)).forEach(m => change(m.key));
        };
        change(key);
        modulesOn = next;
    }
    // The ones picked that come after the first boot.
    readonly property int deferred: (info?.modules ?? []).filter(m => !m.core && isOn(m.key)).length

    // --- From one machine of the config to another ---

    // Everything a machine in hosts/ says about itself becomes the
    // starting choice: who uses it, the keyboard, the modules. No name is
    // the OS's standard machine, which is nobody's: who uses it is left
    // to be typed.
    function pickHost(name: string): void {
        const h = name ? info.hosts.find(h => h.name === name) : info.standard;
        if (!h)
            return;
        host = name;
        laptop = newMachine ? info.hardware.laptop : h.isLaptop;
        username = name ? h.username : "";
        fullName = name ? h.userDescription : "";
        timeZone = h.timeZone;
        locale = h.defaultLocale;
        ssh = h.sshAuthorizedKeys.length > 0;

        const same = k => k.layout === h.keyboardLayout && k.variant === h.keyboardVariant && k.model === h.keyboardModel;
        let known = keyboards.find(same);
        if (!known) {
            known = {
                name: `As ${name || "standard"} has it (${[h.keyboardLayout, h.keyboardVariant, h.keyboardModel].filter(s => s).join(", ")})`,
                layout: h.keyboardLayout,
                variant: h.keyboardVariant,
                model: h.keyboardModel,
                console: h.consoleKeyMap
            };
            keyboards = [known].concat(keyboards.filter(k => !k.name.startsWith("As ")));
        }
        pickKeyboard(known);

        const on = {};
        info.modules.forEach(m => on[m.key] = !h.disabledModules.includes(m.key) && !locked(m.key));
        modulesOn = on;
    }

    // The keyboard chosen is the session's from then on, so the passwords
    // are typed on the keyboard they'll be typed on later.
    function pickKeyboard(k: var): void {
        keyboard = k;
        if (Quickshell.env("SUCCUBI_INSTALLER_COMMAND"))
            return;
        const quoted = s => JSON.stringify(s);
        Quickshell.execDetached(["hyprctl", "eval", `hl.config({ input = { kb_layout = ${quoted(k.layout)}, kb_variant = ${quoted(k.variant)}, kb_model = ${quoted(k.model)} } })`]);
    }

    // --- What's wrong with a page's answers, or "" ---

    readonly property string machineProblem: {
        if (!newMachine)
            return "";
        if (!newName)
            return "Give the new machine a name.";
        if (!/^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$/.test(newName))
            return "A name is lowercase letters, digits and hyphens, and neither starts nor ends with a hyphen.";
        if (info.hosts.some(h => h.name === newName))
            return `There's already a machine called ${newName}: pick it from the list instead.`;
        return "";
    }
    readonly property string userProblem: {
        if (!/^[a-z_][a-z0-9_-]{0,30}$/.test(username))
            return "A username starts with a lowercase letter and has only lowercase letters, digits, - and _.";
        if (username === "root")
            return "root is taken: it's the administrator's account.";
        if (!fullName.trim())
            return "A name to show at the login screen is missing.";
        if (!info.timeZones.includes(timeZone))
            return "Pick a time zone from the list.";
        // Not the language: it isn't for changing here (UserPage.qml).
        return "";
    }
    readonly property string diskProblem: {
        if (!diskInfo)
            return "Pick the disk to install on.";
        if (passphrase.length < 8)
            return "The disk is encrypted: give it a passphrase of 8 characters or more.";
        if (passphrase !== passphraseAgain)
            return "The two passphrases aren't the same.";
        return "";
    }
    readonly property string passwordProblem: {
        if (!password)
            return "A password is missing.";
        if (password !== passwordAgain)
            return "The two passwords aren't the same.";
        if (ownRootPassword && !rootPassword)
            return "The administrator's password is missing.";
        if (ownRootPassword && rootPassword !== rootPasswordAgain)
            return "The administrator's two passwords aren't the same.";
        return "";
    }

    // --- The script ---

    function describe(): void {
        phase = "loading";
        error = "";
        lastLine = "";
        describer.running = true;
    }

    // The choices, as fresh-install.sh's --answers takes them (its
    // header lists them all).
    function answers(): var {
        const h = hostInfo;
        // Not which config repo: the script finds the one it described
        // again, the same way. Nor the age key, for the same reason:
        // info.ageKeyFrom says where it was found, in words, and handed
        // back as the key's file it stopped the install ("isn't a
        // readable file").
        const a = {
            laptop: laptop,
            ssh: ssh,
            disk: disk,
            // The disk page already showed what's wrong with the disk
            // picked: it was chosen knowing it.
            smallDisk: true,
            failingDisk: true,
            luksPassphrase: passphrase,
            password: password,
            modules: info.modules.filter(m => !forced[m.key] && isOn(m.key)).map(m => m.key)
        };
        if (newMachine)
            a.newHost = host ? { name: newName, from: host } : { name: newName };
        else
            a.host = host;
        if (username !== h.username || fullName !== h.userDescription || timeZone !== h.timeZone || locale !== h.defaultLocale)
            a.user = { username: username, name: fullName.trim(), timeZone: timeZone, locale: locale };
        if (keyboard.layout !== h.keyboardLayout || keyboard.variant !== h.keyboardVariant || keyboard.model !== h.keyboardModel)
            a.keyboard = { layout: keyboard.layout, variant: keyboard.variant, model: keyboard.model, console: keyboard.console };
        if (ownRootPassword)
            a.rootPassword = rootPassword;
        return a;
    }

    function install(): void {
        begin();
        answersView.setText(JSON.stringify(answers()));
        installer.running = true;
    }

    // An install that stopped after the disk was set up, carried on from
    // there: the script kept what it needs (--resume), so the answers
    // file has nothing to say, only that nobody is at a terminal.
    function tryAgain(): void {
        begin();
        answersView.setText("{}");
        resumer.running = true;
    }

    function begin(): void {
        phase = "installing";
        agreed = false;
        resumable = false;
        error = "";
        step = "Starting";
        detail = "";
        warnings = [];
        log = [];
        copied = 0;
        total = 0;
    }

    function ended(code: int): void {
        if (code === 0) {
            phase = "done";
        } else {
            error = warnings.length > 0 ? warnings[warnings.length - 1] : "The install stopped.";
            phase = "failed";
        }
    }

    // What the script printed, as SplitParser hands it over: a line, but
    // not always one. An empty line right before another, both arriving
    // at once, comes as a single piece ("\n==> Installing"), and a step's
    // header always follows an empty line: taken as it came, the window
    // went on showing the step before.
    function read(piece: string): void {
        for (const line of piece.split("\n"))
            readLine(line);
    }

    // One line of what the script prints: "==> " starts a step, "!!  "
    // is a warning (or, last, why it stopped), "@@" counts the packages
    // or says a stopped install can be carried on.
    function readLine(line: string): void {
        line = line.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, "").replace(/\r/g, "");
        let match;
        if ((match = line.match(/^@@progress (\d+)$/))) {
            copied = Number(match[1]);
            return;
        }
        if ((match = line.match(/^@@total (\d+)$/))) {
            total = Number(match[1]);
            return;
        }
        if (line === "@@resumable") {
            resumable = true;
            return;
        }
        if (!line.trim())
            return;
        // The whole log is on the new disk (/var/log/fresh-install);
        // here, the end of it.
        log = log.slice(-400).concat([line]);
        if (line.startsWith("==> ")) {
            step = line.slice(4);
            detail = "";
        } else if (line.startsWith("!!  ")) {
            warnings = warnings.concat([line.slice(4)]);
        } else {
            detail = line.trim();
        }
    }

    function reboot(): void {
        Quickshell.execDetached(["systemctl", "reboot"]);
    }

    Process {
        id: describer

        command: root.command.concat(["--describe"])
        stdout: StdioCollector {
            id: described
        }
        stderr: SplitParser {
            // What stopped it is the last thing it said: its own last
            // warning, or failing that whatever came last (sudo's
            // complaint, a command that isn't there).
            onRead: piece => {
                // A piece can be two lines (see read).
                for (let line of piece.split("\n")) {
                    line = line.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, "").trim();
                    if (line.startsWith("!!  "))
                        root.error = line.slice(4);
                    else if (line)
                        root.lastLine = line;
                }
            }
        }
        onExited: code => {
            let found = null;
            try {
                found = JSON.parse(described.text);
            } catch (e) {}
            if (code !== 0 || !found) {
                root.error = code !== 0 && root.error ? root.error : `Couldn't look at this computer: ${root.lastLine || "fresh-install --describe said nothing"}.`;
                root.phase = "failed";
                return;
            }
            root.info = found;
            root.error = "";
            root.newMachine = found.hosts.length === 0;
            root.pickHost(found.suggestedHost);
            const free = found.disks.filter(d => !d.holdsConfig && !d.removable);
            root.disk = free.length === 1 ? free[0].device : "";
            root.phase = "questions";
        }
    }

    FileView {
        id: answersView

        path: root.answersFile
        // Not there until it's written, and gone once it's read.
        printErrors: false
        blockWrites: true
        atomicWrites: true
    }

    Process {
        id: installer

        command: root.command.concat(["--answers", root.answersFile])
        stdout: SplitParser {
            onRead: line => root.read(line)
        }
        stderr: SplitParser {
            onRead: line => root.read(line)
        }
        onExited: code => root.ended(code)
    }

    Process {
        id: resumer

        command: root.command.concat(["--resume", "--answers", root.answersFile])
        stdout: SplitParser {
            onRead: line => root.read(line)
        }
        stderr: SplitParser {
            onRead: line => root.read(line)
        }
        onExited: code => root.ended(code)
    }
}
