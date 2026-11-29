"""Presses a Dubbing AI keybind inside the Windows VM, for the macro pad.

  vm-key.py [options] sound LETTER   play the sound bound to Ctrl+Alt+LETTER
  vm-key.py [options] stop LETTER    Dubbing AI's "stop sounds", on Ctrl+Alt+LETTER

The key goes to the VM's own keyboard (`virsh send-key`), so it works
whether or not the VM's window is focused or open.

`sound` also lets the sound be heard here. Everything the VM plays, the
changed voice and the sounds, goes into the virtual microphone and nowhere
else, so by default a sound is only heard by the others. While one plays,
this loops the virtual microphone into the default output; the loop closes
when the sound ends, since hearing one's own voice through it, about 0.7 s
late, is unpleasant. How long a sound is comes from Dubbing AI's own
keybind list, read from the VM through the guest agent.
"""
import argparse
import base64
import fcntl
import json
import os
import subprocess
import sys
import time

# The loop stays open this long past the sound's own length: the time from
# the key press to the sound arriving here (measured at about 0.7 s), and
# some slack.
MARGIN = 1.5
# How long it's open before the sound's length is known, and at least.
PROVISIONAL = 2.5
# When the length can't be found (no guest agent, a sound without a keybind).
FALLBACK = 10.0

RUNTIME = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "macropad")
DEADLINE = os.path.join(RUNTIME, "monitor-until")
LOCK = os.path.join(RUNTIME, "monitor.lock")
CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME", os.path.expanduser("~/.cache")), "macropad")
SBCONFIG_PATH = os.path.join(CACHE, "sbconfig-path")

POWERSHELL = r"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"
# Dubbing AI keeps one soundboard file per account; the one in use is the
# one written last.
FIND_SBCONFIG = (
    r"Get-ChildItem 'C:\Users\*\AppData\Local\DubbingAI\cache\*\sbconfig' -ErrorAction SilentlyContinue"
    " | Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName"
)


def virsh(args, *arguments, timeout=10):
    return subprocess.run(["virsh", "-c", "qemu:///system", *arguments],
                          capture_output=True, text=True, timeout=timeout)


def agent(args, command, **arguments):
    result = virsh(args, "qemu-agent-command", args.vm,
                   json.dumps({"execute": command, "arguments": arguments}))
    if result.returncode:
        raise RuntimeError(result.stderr.strip())
    return json.loads(result.stdout)["return"]


def guest_file(args, path):
    handle = agent(args, "guest-file-open", path=path, mode="r")
    try:
        data = b""
        while True:
            chunk = agent(args, "guest-file-read", handle=handle, count=65536)
            data += base64.b64decode(chunk.get("buf-b64", ""))
            if chunk.get("eof") or not chunk.get("count"):
                return data
    finally:
        agent(args, "guest-file-close", handle=handle)


def find_sbconfig(args):
    """Ask Windows where the soundboard file is. Slow (it starts
    PowerShell), so the answer is kept."""
    encoded = base64.b64encode(FIND_SBCONFIG.encode("utf-16-le")).decode()
    pid = agent(args, "guest-exec", path=POWERSHELL, **{
        "arg": ["-NoProfile", "-NonInteractive", "-EncodedCommand", encoded],
        "capture-output": True})["pid"]
    for _ in range(40):
        status = agent(args, "guest-exec-status", pid=pid)
        if status["exited"]:
            path = base64.b64decode(status.get("out-data", "")).decode("utf-8", "replace").strip()
            if not path:
                raise RuntimeError("no soundboard file in the VM")
            os.makedirs(CACHE, exist_ok=True)
            with open(SBCONFIG_PATH, "w") as handle:
                handle.write(path)
            return path
        time.sleep(0.25)
    raise RuntimeError("the VM didn't answer")


def sound_length(args, letter):
    """Seconds the sound on Ctrl+Alt+LETTER lasts, per Dubbing AI."""
    try:
        with open(SBCONFIG_PATH) as handle:
            path = handle.read().strip()
        data = guest_file(args, path)
    except (OSError, RuntimeError, ValueError):
        data = guest_file(args, find_sbconfig(args))
    wanted = {"ctrl", "alt", letter.lower()}
    for sound in json.loads(base64.b64decode(data)).get("keys", {}).values():
        if {part.strip().lower() for part in sound.get("keyStr", "").split("+")} == wanted:
            return sound.get("duration", 0) / 1000
    raise LookupError(f"no sound has Ctrl+Alt+{letter} as its keybind")


def monitor_until(when, extend):
    """Set when the loop closes; with `extend`, only ever later, so a short
    sound doesn't cut off a long one that's still playing."""
    os.makedirs(RUNTIME, exist_ok=True)
    with open(DEADLINE, "a+") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        handle.seek(0)
        try:
            current = float(handle.read())
        except ValueError:
            current = 0.0
        handle.seek(0)
        handle.truncate()
        handle.write(repr(max(current, when) if extend else when))


def deadline():
    try:
        with open(DEADLINE) as handle:
            return float(handle.read())
    except (OSError, ValueError):
        return 0.0


def run_monitor(args):
    """Hold the loop open until the deadline passes. One at a time: a
    second loop would double the volume."""
    lock = open(LOCK, "w")
    for attempt in range(10):
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            break
        except OSError:
            # Another one is running and will see the new deadline, unless
            # it's just closing; then this one takes over.
            time.sleep(0.05)
    else:
        return
    loop = subprocess.Popen([
        args.pw_loopback, "--name", "macropad-monitor",
        # The sink's monitor, and no other source if the sink is missing:
        # falling back to the default input would loop the microphone.
        "--capture", args.sink,
        "--capture-props", "stream.capture.sink=true node.passive=true node.dont-fallback=true",
        "--playback-props", 'node.description="Soundboard monitor"',
    ], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        while time.time() < deadline() and loop.poll() is None:
            time.sleep(0.05)
    finally:
        loop.terminate()


def press(args, letter):
    return subprocess.Popen(
        ["virsh", "-c", "qemu:///system", "send-key", args.vm, "--codeset", "linux",
         "--holdtime", str(args.hold), "KEY_LEFTCTRL", "KEY_LEFTALT", f"KEY_{letter.upper()}"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def not_running(args):
    subprocess.run([args.notify_send, "-a", "Macro pad", "-i", "input-keyboard",
                    "Soundboard", "The Windows VM isn't running."])


def cmd_sound(args):
    start = time.time()
    monitor_until(start + PROVISIONAL, extend=True)
    if os.fork() == 0:
        os.setsid()
        try:
            run_monitor(args)
        finally:
            os._exit(0)
    key = press(args, args.letter)
    try:
        length = sound_length(args, args.letter)
    except Exception:
        length = FALLBACK
    monitor_until(start + length + MARGIN, extend=True)
    if key.wait() != 0:
        monitor_until(0.0, extend=False)
        not_running(args)


def cmd_stop(args):
    key = press(args, args.letter)
    # Let what's already on its way through still be heard ending.
    monitor_until(time.time() + 0.3, extend=False)
    if key.wait() != 0:
        not_running(args)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--vm", required=True, help="the VM's libvirt name")
    parser.add_argument("--sink", required=True, help="the sink the VM's audio plays into")
    parser.add_argument("--hold", type=int, default=200, help="how long the keys are held, in ms")
    parser.add_argument("--pw-loopback", default="pw-loopback")
    parser.add_argument("--notify-send", default="notify-send")
    commands = parser.add_subparsers(dest="command", required=True)
    for name, run in (("sound", cmd_sound), ("stop", cmd_stop)):
        command = commands.add_parser(name)
        command.add_argument("letter")
        command.set_defaults(run=run)
    args = parser.parse_args()
    args.run(args)


if __name__ == "__main__":
    main()
