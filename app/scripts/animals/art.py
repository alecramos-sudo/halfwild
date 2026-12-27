"""Reads and writes the drawings of the dolphin and the corgi, so another animal can wear them.

A frame is (left, top, rows): rows of codes, art pixels, from the frame's anchor. What a code asks of
the light is written at the top of each shader (app/Agent/World/IslandPixel<Name>.metal).
"""
import collections
import pathlib
import re

WORLD = pathlib.Path(__file__).resolve().parents[2] / "Agent" / "World"


def _table(source, name):
    return re.search(r"constant \w+ " + name + r"\[\d+\]\s*=\s*\{(.*?)\n?\};", source, re.S).group(1)


def _numbers(text):
    text = re.sub(r"//.*", "", text)
    return [int(n, 0) for n in re.findall(r"-?(?:0x[0-9a-fA-F]+|\d+)", text)]


def swift_numbers(path, name):
    """A `static let` list of numbers in a simulation."""
    source = (WORLD / path).read_text()
    body = re.search(r"static let " + name + r"\b[^=]*=\s*\[(.*?)\n    \]", source, re.S).group(1)
    return [float(n) for n in re.findall(r"-?\d+(?:\.\d+)?", re.sub(r"//.*", "", body))]


def words(values, per=12, hexed=False):
    text = [hex(v) if hexed else str(v) for v in values]
    return "\n".join(",".join(text[i:i + per]) + "," for i in range(0, len(text), per))


# MARK: The dolphin's: five pixels to a word, each a number into a list of at most 64 codes

def read_dolphin():
    source = (WORLD / "IslandPixelDolphin.metal").read_text()
    codes, pixels, rows = (_numbers(_table(source, n)) for n in ("pd_codes", "pd_px", "pd_rows"))
    frames, names = [], []
    for first, left, top, w, h, name in re.findall(
            r"int4\((-?\d+), (-?\d+), (-?\d+), (\d+) \| \((\d+) << 8\)\),?\s*// \d+ (\S+)", source):
        first, w, h = int(first), int(w), int(h)
        grid = [[0] * w for _ in range(h)]
        for y in range(h):
            row = rows[first + y]
            start, inset = row & 0x1FFFF, (row >> 17) & 127
            for x in range(row >> 24):
                at = start + x
                grid[y][inset + x] = codes[(pixels[at // 5] >> (at % 5 * 6)) & 63]
        frames.append((int(left), int(top), grid))
        names.append(name)
    return frames, names


def few(frames, most):
    """At most this many codes: the rarest take the nearest slope of the same coat."""
    def apart(a, b):
        a, b = (a - 16) % 48, (b - 16) % 48
        turn = abs(a % 12 - b % 12)
        return abs(a // 12 - b // 12) * 3 + min(turn, 12 - turn)
    count = collections.Counter(c for _, _, g in frames for row in g for c in row if c)
    swap = {}
    while len(count) + 1 > most:
        c = min((c for c in count if c >= 16), key=count.get)
        n = count.pop(c)
        to = min((k for k in count if k >= 16 and (k - 16) // 48 == (c - 16) // 48), key=lambda k: apart(c, k))
        count[to] += n
        swap = {a: to if b == c else b for a, b in swap.items()} | {c: to}
    return [(l, t, [[swap.get(c, c) for c in row] for row in g]) for l, t, g in frames]


def write_dolphin(frames, names):
    """The tables for a shader that is the dolphin's with other drawings (PIXEL_DRESS)."""
    frames = few([trim(f) for f in frames], 64)
    used = sorted({c for _, _, g in frames for row in g for c in row} | {0})
    number = {c: i for i, c in enumerate(used)}
    pixels, rows, places = [], [], []
    for (left, top, grid), name in zip(frames, names):
        places.append(f"    int4({len(rows)}, {left}, {top}, {len(grid[0])} | ({len(grid)} << 8)),  // {len(places)} {name}")
        for row in grid:
            on = [x for x, c in enumerate(row) if c]
            a, b = (on[0], on[-1] + 1) if on else (0, 0)
            rows.append(len(pixels) | a << 17 | (b - a) << 24)
            pixels += [number[c] for c in row[a:b]]
    assert len(pixels) < 1 << 17
    packed = [sum(p << 6 * i for i, p in enumerate(pixels[at:at + 5])) for at in range(0, len(pixels), 5)]
    return "\n".join([
        f"constant uchar pd_codes[{len(used)}]={{", words(used, 35), "};",
        f"constant uint pd_px[{len(packed)}]={{", words(packed), "};",
        f"constant uint pd_rows[{len(rows)}]={{", words(rows), "};",
        f"constant int4 pd_frames[{len(frames)}] = {{", *places, "};",
        f"constant int pd_last = {len(frames) - 1};"])


# MARK: The corgi's: runs of one code, a byte each

def read_corgi():
    source = (WORLD / "IslandPixelCorgi.metal").read_text()
    runs, rows, places = (_numbers(_table(source, n)) for n in ("cg_runs", "cg_rows", "cg_frames"))
    frames = []
    for i in range(0, len(places), 4):
        first, left, top, size = places[i:i + 4]
        w, h = size & 255, size >> 8 & 255
        grid = [[0] * w for _ in range(h)]
        for y in range(h):
            r, x = first + y, 0
            at = rows[r >> 1] >> (r & 1) * 16 & 0xFFFF
            while x < w:
                b = runs[at >> 2] >> (at & 3) * 8 & 255
                at += 1
                if b == 0:
                    break
                for _ in range(b >> 4):
                    if x < w:
                        grid[y][x] = b & 15
                    x += 1
        frames.append((left, top, grid))
    return frames


def write_corgi(frames):
    frames = [trim(f) for f in frames]
    data, known, starts, places = [], {}, [], []
    for left, top, grid in frames:
        places.append((len(starts), left, top, len(grid[0]) | len(grid) << 8))
        for row in grid:
            end = max((x + 1 for x, c in enumerate(row) if c), default=0)
            out, x = [], 0
            while x < end:
                n = 1
                while x + n < end and row[x + n] == row[x] and n < 15:
                    n += 1
                out.append(row[x] | n << 4)
                x += n
            out = tuple(out + [0])
            if out not in known:
                known[out] = len(data)
                data += out
            starts.append(known[out])
    assert len(data) < 1 << 16
    data += [0] * (-len(data) % 4)
    starts += [0] * (len(starts) % 2)
    runs = [sum(b << 8 * i for i, b in enumerate(data[at:at + 4])) for at in range(0, len(data), 4)]
    pairs = [starts[i] | starts[i + 1] << 16 for i in range(0, len(starts), 2)]
    return "\n".join([
        f"constant uint cg_runs[{len(runs)}]={{", words(runs), "};",
        f"constant uint cg_rows[{len(pairs)}]={{", words(pairs), "};",
        f"constant short4 cg_frames[{len(places)}]={{",
        words(["{%d,%d,%d,%d}" % p for p in places], 10), "};",
        f"constant int cg_count = {len(places)};"])


# MARK: Frames as places

def pixels(frame):
    left, top, grid = frame
    return {(left + x, top + y): c for y, row in enumerate(grid) for x, c in enumerate(row) if c}


def frame(places):
    xs, ys = [p[0] for p in places], [p[1] for p in places]
    left, top = min(xs), min(ys)
    grid = [[0] * (max(xs) - left + 1) for _ in range(max(ys) - top + 1)]
    for (x, y), c in places.items():
        grid[y - top][x - left] = c
    return left, top, grid


def trim(f):
    return frame(pixels(f))


def sheet(frames, color, path, columns=10, cell=(76, 60), zoom=4, only=None, marks=None):
    """A picture of many frames, to look at."""
    from PIL import Image, ImageDraw
    only = list(range(len(frames))) if only is None else only
    w, h = cell
    image = Image.new("RGB", (columns * w * zoom, -(-len(only) // columns) * h * zoom), (12, 14, 22))
    draw = ImageDraw.Draw(image)
    for i, n in enumerate(only):
        ox, oy = i % columns * w + w // 2, i // columns * h + h // 2
        for (x, y), c in pixels(frames[n]).items():
            draw.rectangle([(ox + x) * zoom, (oy + y) * zoom, (ox + x + 1) * zoom - 1, (oy + y + 1) * zoom - 1], fill=color(n, c))
        for x, y, c in (marks(n) if marks else []):
            draw.ellipse([(ox + x) * zoom - 2, (oy + y) * zoom - 2, (ox + x) * zoom + 2, (oy + y) * zoom + 2], fill=c)
        draw.text((i % columns * w * zoom + 3, i // columns * h * zoom + 2), str(n), fill=(255, 255, 120))
    image.save(path)
