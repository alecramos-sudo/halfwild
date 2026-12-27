# The Lock Screen card's clock fonts. iOS runs nothing of ours while the card is up, but it does
# turn a timer's text by itself, once a second. In these fonts a digit is either a solid block or
# nothing, so a timer in one is a shutter that opens and shuts by the second, and a row of them,
# each started a little after the last, shows a row of pictures one after another (CardFilm.swift).
#
#   CardClockLoop.ttf   open on seconds that end in 0 or 5: one second in every five
#   CardClockStep.ttf   open on 1: a timer that stops at one second opens once and stays open
#
# Every digit is one em wide and the colon has no width, so the seconds' last digit is always the
# last em of the line. Needs nothing but Python: python3 app/scripts/make_card_clock.py
import os, struct

OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "AgentWidgets/Fonts")
EM = 1000


def table_sum(data):
    data += b"\0" * (-len(data) % 4)
    return sum(struct.unpack(">%dI" % (len(data) // 4), data)) & 0xFFFFFFFF


def block():
    """One em square, clockwise."""
    head = struct.pack(">hhhhh", 1, 0, 0, EM, EM)
    points = struct.pack(">HH", 3, 0) + bytes([1, 1, 1, 1])
    xs, ys = struct.pack(">hhhh", 0, 0, EM, 0), struct.pack(">hhhh", 0, EM, 0, -EM)
    glyph = head + points + xs + ys
    return glyph + b"\0" * (-len(glyph) % 4)


def font(name, open_on):
    # Glyphs: 0 missing, 1 no width (colon, space), 2 shut, 3 open.
    glyphs = [b"", b"", b"", block()]
    widths = [(0, 0), (0, 0), (EM, 0), (EM, 0)]
    codes = {0x20: 1, 0x3A: 1, 0x2E: 1, **{0x30 + d: 3 if d in open_on else 2 for d in range(10)}}
    loca, at = [0], 0
    for g in glyphs:
        at += len(g)
        loca.append(at)
    # cmap format 4, one segment for each code.
    keys = sorted(codes) + [0xFFFF]
    n = len(keys)
    power = 1
    while power * 2 <= n:
        power *= 2
    deltas = [(codes[k] - k) & 0xFFFF for k in keys[:-1]] + [1]
    ends = struct.pack(">%dH" % n, *keys)
    body = struct.pack(">HHHH", n * 2, power * 2, power.bit_length() - 1, n * 2 - power * 2) + ends + b"\0\0" + ends \
        + struct.pack(">%dH" % n, *deltas) + b"\0\0" * n
    sub = struct.pack(">HHH", 4, len(body) + 6, 0) + body
    names = {1: name, 2: "Regular", 3: name, 4: name, 5: "Version 1.0", 6: name + "-Regular"}
    text, records = b"", b""
    for i, value in names.items():
        raw = value.encode("utf-16-be")
        records += struct.pack(">HHHHHH", 3, 1, 0x409, i, len(raw), len(text))
        text += raw
    tables = {
        b"OS/2": struct.pack(">HhHHHhhhhhhhhhhh10s4I4sHHHhhhHHIIhhHHH", 4, EM, 400, 5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                             b"\0" * 10, 1, 0, 0, 0, b"HLFW", 0x40, 0x20, 0x3A, EM, 0, 0, EM, 0, 1, 0, EM, EM, 0, 0x20, 0),
        b"cmap": struct.pack(">HHHHI", 0, 1, 3, 1, 12) + sub,
        b"glyf": b"".join(glyphs),
        b"head": struct.pack(">IIIIHHQQhhhhHHhhh", 0x10000, 0x10000, 0, 0x5F0F3CF5, 3, EM, 0, 0, 0, 0, EM, EM, 0, 8, 2, 1, 0),
        b"hhea": struct.pack(">IhhhHhhhhhhhhhhhH", 0x10000, EM, 0, 0, EM, 0, 0, EM, 1, 0, 0, 0, 0, 0, 0, 0, len(glyphs)),
        b"hmtx": b"".join(struct.pack(">Hh", *w) for w in widths),
        b"loca": struct.pack(">%dI" % len(loca), *loca),
        b"maxp": struct.pack(">IHHHHHHHHHHHHHH", 0x10000, len(glyphs), 4, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0),
        b"name": struct.pack(">HHH", 0, len(names), 6 + len(records)) + records + text,
        b"post": struct.pack(">IIhhIIIII", 0x30000, 0, 0, 0, 1, 0, 0, 0, 0),
    }
    count = len(tables)
    directory = struct.pack(">IHHHH", 0x10000, count, 128, 3, count * 16 - 128)
    offset, data, start = 12 + 16 * count, b"", {}
    for tag in sorted(tables):
        raw = tables[tag]
        start[tag] = offset + len(data)
        directory += struct.pack(">4sIII", tag, table_sum(raw), offset + len(data), len(raw))
        data += raw + b"\0" * (-len(raw) % 4)
    whole = bytearray(directory + data)
    struct.pack_into(">I", whole, start[b"head"] + 8, (0xB1B0AFBA - table_sum(bytes(whole))) & 0xFFFFFFFF)
    path = os.path.join(OUT, name + ".ttf")
    with open(path, "wb") as f:
        f.write(whole)
    print(os.path.basename(path), len(whole), "bytes")


os.makedirs(OUT, exist_ok=True)
font("CardClockLoop", {0, 5})
font("CardClockStep", {1})
