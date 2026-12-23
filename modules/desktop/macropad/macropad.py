"""macropad: command-line companion to the macro pad configurator.

  macropad probe          what the pad says it is, and what it's set to
  macropad backup NAME    save its settings as a backup the app can load
  macropad flash [FILE]   write a layout to the pad, then read it back
  macropad led N COLOUR   set the lighting of profile N
  macropad restore FILE   write a backup's exact records back to the pad
  macropad watch          show what the pad sends as its keys are pressed

It uses the configurator's own code to talk to the pad (configurador-gui.py,
patched to this pad's record layout, k884x.py), so the app and this tool
write the same bytes. A layout is a JSON file in the app's backup format:

  {"name": "...", "layers": {"1": {"<slot>": "ctrl-f13", ...}, "2": ..., "3": ...}}

Slots 1-12 are the keys, 16-18 the first knob (left turn, press, right turn)
and 19-21 the second. A layout may also set profiles' lighting:

  "lighting": {"1": {"colour": "orange", "effect": "on"}}

`flash` without a file uses the layout this NixOS config generates
(desktop/macropad.nix).
"""
import argparse
import importlib.util
import json
import os
import select
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import k884x  # noqa: E402

_spec = importlib.util.spec_from_file_location("mcore", os.path.join(HERE, "configurador-gui.py"))
mcore = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(mcore)

CONFIG_DIR = os.path.dirname(mcore.LOCAL_PROFILE)
BACKUP_DIR = os.path.join(CONFIG_DIR, "backups")
DEFAULT_LAYOUT = os.path.join(BACKUP_DIR, "succubios.json")

SLOTS = list(range(1, 13)) + list(range(16, 22))
LAYERS = (1, 2, 3)


def die(message):
    sys.exit(f"macropad: {message}")


def open_pad():
    pad = mcore.Pad()
    if pad.connect():
        if mcore.find_target()[0]:
            die("the pad is there but can't be opened. Unplug it and plug it back in; "
                "if that doesn't help, the udev rule from desktop/macropad.nix isn't deployed.")
        die("pad not found (USB 514c:8850). Is it plugged in by cable?")
    return pad


def identify(pad):
    """The (keys, knobs) the pad reports, or die: a pad that doesn't answer
    this doesn't speak the protocol this tool writes."""
    keys, knobs = pad.identity()
    if keys is None:
        die("the pad didn't answer the identity request. Its firmware isn't the "
            "one this tool knows; nothing was written.")
    return keys, knobs


def read_records(pad, keys, knobs):
    """{layer: {slot: raw record}}, as the pad reports them."""
    result = {}
    for layer in LAYERS:
        # Anything still queued would be mistaken for the end of the answer.
        while select.select([pad.h], [], [], 0.15)[0]:
            os.read(pad.h, 65)
        result[layer] = {raw[2]: bytes(raw) for raw in pad.read_layer(layer, keys, knobs) if len(raw) >= 16}
    return result


def as_text(records):
    """{layer: {slot: macro text}} from raw records; "" for an empty control."""
    return {layer: {slot: mcore.decode_record_macro(raw) or "" for slot, raw in slots.items()}
            for layer, slots in records.items()}


def check_dialect(records):
    """Die unless the pad's records are in the layout this tool writes.

    The same USB id is sold with another firmware that stores bindings
    differently. Writing this layout to it (or its layout to this pad)
    leaves every written key dead, and the pad reports no error."""
    seen = [raw for slots in records.values() for raw in slots.values()]
    if not seen:
        die("the pad returned none of its settings, so its firmware can't be checked; nothing was written.")
    odd = [raw for raw in seen if not k884x.looks_right(raw)]
    if odd:
        die("the pad's settings aren't stored the way this tool writes them "
            f"(e.g. {odd[0][:16].hex(' ')}). It has a different firmware; nothing was written.")


def load_layout(path):
    try:
        with open(path) as handle:
            data = json.load(handle)
    except OSError as error:
        die(f"can't read {path}: {error.strerror}")
    except ValueError as error:
        die(f"{path} isn't valid JSON: {error}")
    layers = {}
    for layer_text, binds in (data.get("layers") or {}).items():
        layer = int(layer_text)
        if layer not in LAYERS:
            die(f"{path}: there is no profile {layer}")
        layers[layer] = {int(slot): str(text) for slot, text in binds.items()}
    return data, layers


def lighting_of(data, path):
    """{layer: (colour, effect)} from a layout's "lighting", checked."""
    result = {}
    for layer_text, light in (data.get("lighting") or {}).items():
        layer = int(layer_text)
        colour, effect = light.get("colour", "white"), light.get("effect", "on")
        if layer not in LAYERS or colour not in k884x.COLOURS or effect not in k884x.EFFECTS:
            die(f"{path}: profile {layer_text} can't be lit {colour!r} with effect {effect!r}")
        result[layer] = (colour, effect)
    return result


def write_lighting(pad, lighting):
    """Send the lighting records. The pad can't report its lighting, so
    this is the one write that isn't read back."""
    for layer, (colour, effect) in sorted(lighting.items()):
        for message in ([k884x.led_record(layer, colour, effect)], k884x.LED_FINISH):
            for part in message:
                if pad.send(part):
                    die("a write failed; run it again")
        # The firmware shows a seam between two settings that arrive while
        # an effect is still running.
        time.sleep(0.3)
        print(f"profile {layer} lighting: {colour}, {effect} (the pad can't confirm this one)")


def save_backup(name, slug, records):
    """The app's backup format (`layers`), plus the raw records, which is
    what `restore` writes back: text can't express every setting."""
    os.makedirs(BACKUP_DIR, exist_ok=True)
    path = os.path.join(BACKUP_DIR, slug + ".json")
    data = {
        "name": name,
        "saved": time.strftime("%Y-%m-%d %H:%M"),
        "layers": {str(layer): {str(slot): text for slot, text in sorted(binds.items()) if text}
                   for layer, binds in as_text(records).items()},
        "records": [{"profile": layer, "slot": slot, "hex": raw.hex(" ")}
                    for layer, slots in sorted(records.items()) for slot, raw in sorted(slots.items())],
    }
    with open(path, "w") as handle:
        json.dump(data, handle, indent=1)
    return path


def remember_locally(layers):
    """Merge into the app's local profile, which it falls back on for a
    control the pad doesn't report."""
    try:
        with open(mcore.LOCAL_PROFILE) as handle:
            local = json.load(handle)
    except (OSError, ValueError):
        local = {}
    stored = local.setdefault("layers", {})
    for layer, binds in layers.items():
        stored.setdefault(str(layer), {}).update({str(slot): text for slot, text in binds.items()})
    os.makedirs(CONFIG_DIR, exist_ok=True)
    temporary = mcore.LOCAL_PROFILE + ".tmp"
    with open(temporary, "w") as handle:
        json.dump(local, handle, indent=1)
    os.replace(temporary, mcore.LOCAL_PROFILE)


def control_name(slot):
    if slot <= 12:
        return f"key slot {slot:2}"
    knob, action = divmod(slot - 16, 3)
    return f"knob {knob + 1} {('left', 'press', 'right')[action]:5}"


# --- Commands ---

def cmd_probe(args):
    pad = open_pad()
    keys, knobs = identify(pad)
    print(f"{pad.path}: {keys} keys, {knobs} knobs")
    records = read_records(pad, keys, knobs)
    pad.close()
    texts = as_text(records)
    for layer in LAYERS:
        print(f"profile {layer}:")
        if not records[layer]:
            print("  (nothing read)")
        for slot, raw in sorted(records[layer].items()):
            shown = raw[:16].hex(" ") if args.raw else (texts[layer][slot] or "(empty or not a key this tool names)")
            print(f"  {control_name(slot)}  {shown}")
    if any(not k884x.looks_right(raw) for slots in records.values() for raw in slots.values()):
        print("\nSome records aren't in the layout this tool writes: this pad has a different firmware.")


def cmd_backup(args):
    slug = "".join(c for c in args.name.lower().replace(" ", "-") if c.isalnum() or c in "-_")[:40]
    if not slug:
        die("the backup needs a name with letters or digits")
    if slug == "succubios":
        die("that name is this config's own layout")
    pad = open_pad()
    keys, knobs = identify(pad)
    path = save_backup(args.name, slug, read_records(pad, keys, knobs))
    pad.close()
    print(f"saved all three profiles to {path}")


def prepare(pad, force):
    """The checks before any write; returns the pad's current records."""
    keys, knobs = identify(pad)
    if (keys, knobs) != (12, 2) and not force:
        die(f"the pad reports {keys} keys and {knobs} knobs, not 12 and 2. "
            "Slot numbers differ between models, so nothing was written (--force to write anyway).")
    records = read_records(pad, keys, knobs)
    check_dialect(records)
    # Keep what the pad had the first time it's written to.
    if not os.path.exists(os.path.join(BACKUP_DIR, "before-first-flash.json")):
        path = save_backup("Before first flash", "before-first-flash", records)
        print(f"saved the pad's current settings to {path}")
    return keys, knobs


def cmd_flash(args):
    data, layers = load_layout(args.layout)
    if not layers:
        die(f"{args.layout} has no layers")
    # A single slot is a test of that slot; lighting stays out of it.
    lighting = {} if args.slot else lighting_of(data, args.layout)
    if args.profile:
        layers = {layer: binds for layer, binds in layers.items() if layer == args.profile}
        lighting = {layer: light for layer, light in lighting.items() if layer == args.profile}
    if args.slot:
        layers = {layer: {slot: text for slot, text in binds.items() if slot == args.slot}
                  for layer, binds in layers.items()}
    writes = [(layer, slot, text) for layer in sorted(layers) for slot, text in sorted(layers[layer].items())]
    if not writes:
        die("nothing to write with that --profile/--slot")

    # Every binding has to parse before the first byte is sent.
    records = []
    for layer, slot, text in writes:
        if slot not in SLOTS:
            die(f"slot {slot} doesn't exist on this pad (keys are 1-12, knobs 16-21)")
        try:
            records.append(mcore.build_record(slot, layer, mcore.parse_binding(text)))
        except ValueError as error:
            die(f"profile {layer} slot {slot}: {error}")

    if args.dry_run:
        for (layer, slot, text), record in zip(writes, records):
            print(f"profile {layer} {control_name(slot)} {text:18} {bytes(record).hex(' ')}")
        for layer, (colour, effect) in sorted(lighting.items()):
            print(f"profile {layer} lighting   {colour + ', ' + effect:18} "
                  f"{bytes(k884x.led_record(layer, colour, effect)).hex(' ')}")
        return

    pad = open_pad()
    keys, knobs = prepare(pad, args.force)
    for layer, slot, text in writes:
        pad.write_binding(slot, layer, text)
    print(f"wrote {len(writes)} bindings")

    current = as_text(read_records(pad, keys, knobs))
    write_lighting(pad, lighting)
    pad.close()
    wrong = [(layer, slot, text, current.get(layer, {}).get(slot))
             for layer, slot, text in writes if current.get(layer, {}).get(slot) != text]
    for layer, slot, text, got in wrong:
        print(f"  MISMATCH profile {layer} {control_name(slot)}: wrote {text!r}, pad has {got!r}")
    if wrong:
        die(f"{len(wrong)} bindings didn't read back as written")
    print(f"read back all {len(writes)}: as written")
    remember_locally(layers)


def cmd_led(args):
    pad = open_pad()
    prepare(pad, args.force)
    write_lighting(pad, {args.profile: (args.colour, args.effect)})
    pad.close()


def cmd_restore(args):
    data, _ = load_layout(args.backup)
    saved = data.get("records")
    if not saved:
        die(f"{args.backup} has no raw records; write its layers with `macropad flash` instead")
    records = [bytes.fromhex(entry["hex"]) for entry in saved]
    odd = [raw for raw in records if not k884x.looks_right(raw) or raw[2] not in SLOTS or raw[3] not in LAYERS]
    if odd:
        die(f"{args.backup} holds a record this tool wouldn't write: {odd[0][:16].hex(' ')}")

    pad = open_pad()
    keys, knobs = prepare(pad, args.force)
    for raw in records:
        # A read-back record is the write record with another command byte.
        if pad.send([raw[0], k884x.WRITE] + list(raw[2:])):
            die("a write failed; run it again")
        for message in k884x.FINISH:
            if pad.send(message):
                die("a write failed; run it again")
    current = read_records(pad, keys, knobs)
    pad.close()
    wrong = [raw for raw in records if current.get(raw[3], {}).get(raw[2]) != raw]
    if wrong:
        die(f"{len(wrong)} of {len(records)} records didn't read back as written")
    print(f"restored {len(records)} records from {args.backup}: all read back as written")
    remember_locally(as_text(current))


def cmd_watch(args):
    labels = {}
    if os.path.exists(args.layout):
        data, _ = load_layout(args.layout)
        labels = data.get("labels") or {}

    node = None
    for path, vid, pid in mcore._hidraw_nodes():
        if (vid, pid) != (mcore.TARGET_VID, mcore.TARGET_PID):
            continue
        device = os.path.realpath(f"/sys/class/hidraw/{os.path.basename(path)}/device")
        try:
            with open(os.path.join(device, os.pardir, "bInterfaceNumber")) as handle:
                if handle.read().strip() == "01":
                    node = path
        except OSError:
            pass
    if not node:
        die("pad not found (USB 514c:8850). Is it plugged in by cable?")
    try:
        fd = os.open(node, os.O_RDONLY)
    except PermissionError:
        die("no permission to open the pad. Unplug it and plug it back in.")

    names = {code: name for name, code in mcore.KEYCODES.items()}
    print("Press keys and turn the knobs (Ctrl+C to stop).", flush=True)
    deadline = time.monotonic() + args.seconds if args.seconds else None
    try:
        while deadline is None or time.monotonic() < deadline:
            ready, _, _ = select.select([fd], [], [], 0.5)
            if not ready:
                continue
            report = os.read(fd, 64)
            if not report:
                continue
            if report[0] in (1, 4) and len(report) >= 4:
                # Keyboard: report id, modifier bits, a reserved byte, key codes.
                keys = [code for code in report[3:] if code]
                if not keys:
                    continue
                mods = [name for bit, name in enumerate(k884x.MODIFIER_NAMES) if report[1] >> bit & 1]
                text = "-".join(mods + [names.get(keys[0], f"<{keys[0]:#04x}>")])
                if len(keys) > 1:
                    text += " +" + "+".join(names.get(code, f"<{code:#04x}>") for code in keys[1:])
            elif report[0] == 5 and len(report) >= 3:
                usage = report[1] | report[2] << 8
                if not usage:
                    continue
                text = f"media key {usage:#06x}"
            elif report[0] == 2 and len(report) >= 5:
                if not any(report[1:5]):
                    continue
                text = f"mouse: buttons {report[1]:#04x}, wheel {int.from_bytes(report[4:5], signed=True)}"
            else:
                text = "report " + report.hex(" ")
            label = labels.get(text)
            print(f"{text:22} {label}" if label else text, flush=True)
    except KeyboardInterrupt:
        pass
    finally:
        os.close(fd)


def main():
    parser = argparse.ArgumentParser(prog="macropad", description="Macro pad (USB 514c:8850) from the command line.")
    commands = parser.add_subparsers(dest="command", required=True)

    probe = commands.add_parser("probe", help="what the pad says it is, and what it's set to")
    probe.add_argument("--raw", action="store_true", help="print the records as bytes")
    probe.set_defaults(run=cmd_probe)

    backup = commands.add_parser("backup", help="save the pad's settings as a backup the app can load")
    backup.add_argument("name")
    backup.set_defaults(run=cmd_backup)

    flash = commands.add_parser("flash", help="write a layout to the pad, then read it back")
    flash.add_argument("layout", nargs="?", default=DEFAULT_LAYOUT, help="layout file (default: this config's)")
    flash.add_argument("--profile", type=int, choices=LAYERS, help="only this profile")
    flash.add_argument("--slot", type=int, help="only this slot")
    flash.add_argument("--dry-run", action="store_true", help="print the bytes without touching the pad")
    flash.add_argument("--force", action="store_true", help="write even if the pad isn't a 12-key, 2-knob one")
    flash.set_defaults(run=cmd_flash)

    led = commands.add_parser("led", help="set the lighting of one profile")
    led.add_argument("profile", type=int, choices=LAYERS)
    led.add_argument("colour", choices=sorted(k884x.COLOURS), help="the firmware's palette; no other colours exist")
    led.add_argument("effect", nargs="?", default="on", choices=sorted(k884x.EFFECTS, key=k884x.EFFECTS.get))
    led.add_argument("--force", action="store_true", help="write even if the pad isn't a 12-key, 2-knob one")
    led.set_defaults(run=cmd_led)

    restore = commands.add_parser("restore", help="write a backup's exact records back to the pad")
    restore.add_argument("backup", help="a file made by `macropad backup`")
    restore.add_argument("--force", action="store_true", help="write even if the pad isn't a 12-key, 2-knob one")
    restore.set_defaults(run=cmd_restore)

    watch = commands.add_parser("watch", help="show what the pad sends as its keys are pressed")
    watch.add_argument("--layout", default=DEFAULT_LAYOUT, help="layout file to name the controls from")
    watch.add_argument("--seconds", type=float, help="stop after this long")
    watch.set_defaults(run=cmd_watch)

    args = parser.parse_args()
    args.run(args)


if __name__ == "__main__":
    main()
