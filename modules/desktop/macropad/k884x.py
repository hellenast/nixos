"""The key-binding records of the pad's firmware (the "884x" dialect).

USB 514c:8850 is sold with at least two incompatible firmwares. The
configurator's author has the one that stores a binding as 3-byte groups
after a `03 FD` header. This pad has the older layout, the same one
ch57x-keyboard-tool calls 884x:

    offset 0   1   2     3      4     5-9   10     11...
           03  FE  slot  layer  kind  0s    count  data

    kind 1, keys:   count accords of [modifier bits, key code]. A lone
                    modifier is count 0 followed by [bits, 0].
    kind 2, media:  [usage low byte, usage high byte]
    kind 3, mouse:  [modifier, buttons, dx, dy, wheel], where `count` is 1
                    for a click and 4 for the wheel

A profile's lighting is one more record, in slot B0 with kind 8, whose only
content is a byte at offset 12: a colour out of a fixed palette in the high
half, an effect in the low half. The LEDs are RGB, but the firmware takes no
other colours, and nothing per key.

Reading a profile back (`03 FA`) returns the same records with FA in place
of FE. The lighting record isn't among them: what a profile's lighting is
set to can't be read. Written in the other firmware's layout, a record is stored as
garbage and the key goes dead, with no error from the pad. `looks_right`
is the check that a pad really speaks this dialect.

Checked on this pad on 2026-11-29: its factory records (keys, lone
modifiers, media keys, the wheel) come out of the functions below byte for
byte, and key combinations written with them read back as written.
`click_record` follows ch57x-keyboard-tool's 884x driver and hasn't been
tried here.

Tables of key names live in configurador-gui.py; this file only deals in
numbers, so that it can be imported from there.
"""

WRITE = 0xFE
READ = 0xFA

KIND_KEYS = 1
KIND_MEDIA = 2
KIND_MOUSE = 3

# The longest sequence the firmware stores.
MAX_ACCORDS = 18

# Bit N of an accord's modifier byte, lowest first (the same order as a USB
# keyboard report).
MODIFIER_NAMES = ["ctrl", "shift", "alt", "win", "rctrl", "rshift", "ralt", "rwin"]

# The one modifier a mouse action can have.
MOUSE_MODIFIERS = {"ctrl": 1, "shift": 2, "alt": 4}

# After each binding: makes the pad store it.
FINISH = ([0x03, 0xAA, 0xAA], [0x03, 0xFD, 0xFE, 0xFF], [0x03, 0xAA, 0xAA])

# Lighting. The palette is the firmware's; any other colour number shows as
# white.
LED_SLOT = 0xB0
KIND_LED = 8
COLOURS = {"white": 0, "red": 1, "orange": 2, "yellow": 3, "green": 4, "cyan": 5, "blue": 6, "purple": 7}
EFFECTS = {
    "off": 0,           # dark
    "on": 1,            # every key lit
    "wave": 2,          # dark; a press sends a wave across the keys
    "wave-reverse": 3,  # the same, the other way
    "press": 4,         # dark; only the pressed key lights
}
# After a lighting record. No AA AA around it, unlike a binding.
LED_FINISH = ([0x03, 0xFD, 0xFE, 0xFF],)


def _header(slot, layer, kind):
    return [0x03, WRITE, slot, layer, kind, 0, 0, 0, 0, 0]


def keys_record(slot, layer, accords):
    """`accords` is a list of (modifier bits, key code); a code of 0 means
    the modifiers alone. An empty list clears the control."""
    if len(accords) > MAX_ACCORDS:
        raise ValueError(f"too long: the pad stores at most {MAX_ACCORDS} steps")
    if not accords:
        return _header(slot, layer, KIND_KEYS) + [0, 0, 0]
    lone_modifier = len(accords) == 1 and accords[0][1] == 0
    record = _header(slot, layer, KIND_KEYS) + [0 if lone_modifier else len(accords)]
    for modifiers, code in accords:
        record += [modifiers & 0xFF, code & 0xFF]
    return record


def media_record(slot, layer, usage):
    return _header(slot, layer, KIND_MEDIA) + [1, usage & 0xFF, usage >> 8 & 0xFF]


def click_record(slot, layer, buttons, modifier=0):
    return _header(slot, layer, KIND_MOUSE) + [1, modifier, buttons & 0xFF]


def wheel_record(slot, layer, delta, modifier=0):
    return _header(slot, layer, KIND_MOUSE) + [4, modifier, 0, 0, 0, delta & 0xFF]


def led_record(layer, colour, effect):
    """The lighting of one profile, by palette colour and effect name."""
    return _header(LED_SLOT, layer, KIND_LED) + [1, 0, COLOURS[colour] << 4 | EFFECTS[effect]]


def looks_right(raw):
    """True for a read-back record in this dialect's layout: bytes 5-9 are
    always zero here, while the other firmware keeps its count at offset 6."""
    return (len(raw) >= 16 and raw[0] == 0x03 and raw[1] == READ
            and raw[4] in (KIND_KEYS, KIND_MEDIA, KIND_MOUSE)
            and not any(raw[5:10])
            and (raw[4] != KIND_KEYS or raw[10] <= MAX_ACCORDS))


def decode(raw):
    """A read-back record as (kind, data):

    ("keys", [(modifier bits, key code), ...])   an empty list when cleared
    ("media", usage)
    ("mouse", {"modifier", "buttons", "wheel"})  wheel is signed
    (None, None)                                 not a record of this dialect
    """
    if not looks_right(raw):
        return None, None
    kind, count = raw[4], raw[10]
    if kind == KIND_MEDIA:
        return "media", raw[11] | raw[12] << 8
    if kind == KIND_MOUSE:
        wheel = raw[15] - 256 if raw[15] > 127 else raw[15]
        return "mouse", {"modifier": raw[11], "buttons": raw[12], "wheel": wheel}
    pairs = [(raw[11 + 2 * i], raw[12 + 2 * i]) for i in range(max(count, 1))]
    return "keys", [(modifiers, code) for modifiers, code in pairs if modifiers or code]
