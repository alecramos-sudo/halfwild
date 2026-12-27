"""Draws the orca over the dolphin's frames, so it swims, leaps and hunts the way the dolphin does.

Every frame of the dolphin has marked points (marksAt in IslandPixelDolphinSim.swift): the beak, the
eye, the fins' tips. From those each frame loses its beak for a blunt head, grows a tall back fin and
broad flippers, and takes the orca's black, white and grey. Run it from anywhere:

    uv run --with pillow app/scripts/animals/orca.py          writes the drawings into the app
    uv run --with pillow app/scripts/animals/orca.py out.png  and a sheet of them to look at
"""
import math
import re
import sys

import art

BLACK, SADDLE, WHITE, FIN, FAR = range(5)
MARKS = "beak gift melon blow eye fin flipper tipN tipF tail".split()
# Head and shoulders out of the water, the rest of it under.
UPRIGHT = re.compile(r"(up|give|nod|laugh|puff|peek|call)\d|half|us|usBlink|tilt|tiltBlink|peekBlink")
SIDES = [(1, 0), (-1, 0), (0, 1), (0, -1)]


def coat(c):
    return (c - 16) // 48 if c >= 16 else None


def dressed(c, new):
    return 16 + new * 48 + (c - 16) % 48


def unit(x, y):
    n = math.hypot(x, y) or 1
    return x / n, y / n


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1]


def less(a, b):
    return a[0] - b[0], a[1] - b[1]


def part(px, near, kind=FIN, within=4.5):
    """The fin whose tip is at `near`: every joined pixel of its coat."""
    start = [p for p, c in px.items() if coat(c) == kind and math.dist(p, near) < within]
    if not start:
        return set()
    seen, todo = set(), [min(start, key=lambda p: math.dist(p, near))]
    while todo:
        p = todo.pop()
        if p in seen:
            continue
        seen.add(p)
        todo += [q for dx in (-1, 0, 1) for dy in (-1, 0, 1)
                 if (q := (p[0] + dx, p[1] + dy)) not in seen and coat(px.get(q, 0)) == kind]
    return seen


def root(px, fin):
    """Where a fin leaves the body: the middle of its pixels that touch it."""
    on = [p for p in fin if any(coat(px.get((p[0] + x, p[1] + y), 0)) in (0, 1, 2) for x, y in SIDES)]
    on = on or list(fin)
    return sum(p[0] for p in on) / len(on), sum(p[1] for p in on) / len(on)


def grown(px, fin, base, along, out, wide, tall):
    """The fin made `wide` times as wide and `tall` times as tall from its root, nearest pixel."""
    new, reach = {}, int(max(math.dist(p, base) for p in fin) * max(wide, tall)) + 2
    bx, by = round(base[0]), round(base[1])
    for x in range(bx - reach, bx + reach + 1):
        for y in range(by - reach, by + reach + 1):
            d = (x - base[0], y - base[1])
            a, b = dot(d, along) / wide, dot(d, out)
            b = b / tall if b > 0 else b
            was = (round(base[0] + along[0] * a + out[0] * b), round(base[1] + along[1] * a + out[1] * b))
            if was in fin:
                new[x, y] = px[was]
    return new


def blade(fin, base, tip, ahead, tall):
    """A clean, tall back fin: straight up in front, a little hollow behind, from the root to its tip."""
    out = less(tip, base)
    high = math.hypot(*out)
    off = unit(*out)
    along = (-off[1], off[0])
    if dot(along, ahead) < 0:
        along = (-along[0], -along[1])
    # As wide at its foot as the dolphin's was, seen from the same side.
    foot = [dot(less(p, base), along) for p in fin if dot(less(p, base), off) < high * 0.45]
    front, rear = max(foot, default=1) + 0.7, min(foot, default=-1) - 0.7
    lean = min(0.0, rear * 0.35)
    high *= tall
    new, reach = {}, int(high) + 8
    for x in range(round(base[0]) - reach, round(base[0]) + reach + 1):
        for y in range(round(base[1]) - reach, round(base[1]) + reach + 1):
            d = less((x, y), base)
            b, a = dot(d, off) / high, dot(d, along)
            if not -0.35 <= b <= 1.0:
                continue
            u = max(b, 0.0)
            a0 = rear + (lean - rear) * u ** 0.72 - 0.45
            a1 = front + (lean - front) * u ** 1.5 + 0.45
            if a0 <= a <= a1:
                edge = along if a > a1 - 1.1 else (-along[0], -along[1]) if a < a0 + 1.1 else None
                facing = round(math.degrees(math.atan2(-edge[1], edge[0])) / 30) % 12 if edge else 0
                new[x, y] = 16 + FIN * 48 + (24 + facing if edge else 0)
    return new


def draw(frame, m, small, whole):
    """small: one of the company's. whole: all of it is in sight, from its nose to its tail."""
    px = art.pixels(frame)
    ahead = unit(*less(m["beak"], ((m["blow"][0] + m["eye"][0]) / 2, (m["blow"][1] + m["eye"][1]) / 2)))
    spine = unit(*less(m["melon"], m["tail"]))
    seen_eye = any(c in (1, 2, 8) and math.dist(p, m["eye"]) < 2.6 for p, c in px.items())
    back, flipper = part(px, m["fin"]), part(px, m["flipper"])
    flipper -= back
    body = {p: c for p, c in px.items() if p not in back and p not in flipper}

    # A heavier body: one more row of skin over the back and under the belly.
    if not small:
        for p, c in list(body.items()):
            if coat(c) in (0, 1, 2) and dot(less(p, m["tail"]), spine) > 5:
                for dx, dy in SIDES:
                    q = (p[0] + dx, p[1] + dy)
                    if q not in px and q not in body and abs(dot((dx, dy), spine)) < 0.8:
                        body[q] = c

    # No beak: the head ends round, a little ahead of the forehead.
    length = 10.0 if not small else 5.0
    past = 3.2 if not small else 1.6
    round_off = lambda s, t: (s / length) ** 1.9 + (abs(t) / half) ** 1.7 <= 1.0
    middle = (m["melon"][0] - ahead[0] * (length - past), m["melon"][1] - ahead[1] * (length - past))
    side = (-ahead[1], ahead[0])
    across = [dot(less(p, middle), side) for p in body if abs(dot(less(p, middle), ahead)) < 1.0]
    if across:
        low, high = min(across), max(across)
        half, mid = (high - low) / 2 + 0.6, (high + low) / 2
        for p in list(body):
            s = dot(less(p, middle), ahead)
            t = dot(less(p, middle), side) - mid
            if s > 0 and not round_off(s, t):
                del body[p]
        # The chin comes up to meet it, so the head is full.
        for x in range(int(middle[0]) - 14, int(middle[0]) + 15):
            for y in range(int(middle[1]) - 14, int(middle[1]) + 15):
                s = dot(less((x, y), middle), ahead)
                t = dot(less((x, y), middle), side) - mid
                if 0 <= s and round_off(s, t) and (x, y) not in px and (x, y) not in body:
                    near = min(body, key=lambda q: math.dist(q, (x, y)))
                    if math.dist(near, (x, y)) < 3.2 and body[near] >= 16:
                        body[x, y] = body[near]

    # Its colors: black over, white under.
    for p, c in body.items():
        k = coat(c)
        if k in (0, 1):
            body[p] = dressed(c, BLACK)

    # The grey saddle behind the back fin.
    if back:
        base = root(px, back)
        up = unit(*less(m["fin"], base))
        at = (base[0] - spine[0] * 5.5 - up[0] * 2.0, base[1] - spine[1] * 5.5 - up[1] * 2.0)
        size = (4.6, 1.8) if not small else (2.2, 1.0)
        skin = set(body)
        for p, c in body.items():
            d = less(p, at)
            # Its outline stays black, or the light along the back would turn it white.
            if all((p[0] + x, p[1] + y) in skin for x, y in SIDES) and coat(c) == BLACK and (dot(d, spine) / size[0]) ** 2 + (dot(d, (-spine[1], spine[0])) / size[1]) ** 2 <= 1:
                body[p] = dressed(c, SADDLE)

    # The white patch over and behind the eye.
    if seen_eye:
        over = less(m["blow"], m["eye"])
        over = unit(*(over[i] - ahead[i] * dot(over, ahead) for i in (0, 1)))
        lift, behind, size = (2.1, 3.6, (3.3, 1.45)) if not small else (1.2, 1.8, (1.6, 0.8))
        if not whole:
            # Up out of the water its brow catches the light, so the patch sits lower, on the black.
            lift, behind, size = 0.4, 5.2, (3.1, 1.9)
        at = (m["eye"][0] - ahead[0] * behind + over[0] * lift, m["eye"][1] - ahead[1] * behind + over[1] * lift)
        # It leans down toward the tail.
        lie = unit(ahead[0] + over[0] * 0.22, ahead[1] + over[1] * 0.22)
        for p, c in body.items():
            d = less(p, at)
            if c >= 16 and coat(c) != FAR and (dot(d, lie) / size[0]) ** 2 + (dot(d, (-lie[1], lie[0])) / size[1]) ** 2 <= 1:
                body[p] = 16 + WHITE * 48 + 3

    # The fins, bigger, over everything else.
    out = dict(body)
    if flipper:
        base = root(px, flipper)
        off = unit(*less(m["flipper"], base))
        new = grown(px, flipper, base, (-off[1], off[0]), off, 1.45, 1.12)
        out.update(new)
        m["flipper"] = max(new, key=lambda p: dot(less(p, base), off))
    if back:
        base = root(px, back)
        tip = less(m["fin"], base)
        # It stands straighter than the dolphin's, and with its tail under water it is seen from in front.
        flat = dot(tip, spine) * (0.75 if whole else 0.0)
        tip = (base[0] + tip[0] - spine[0] * flat, base[1] + tip[1] - spine[1] * flat)
        if not whole:
            # Upright, its back is behind it: the fin stands up from there, clear of the head.
            high = math.dist(tip, base)
            way = unit(*less(tip, base))
            way = unit(way[0], way[1] - 0.75)
            base = (base[0] + way[0] * 0.5, base[1] - 1.5)
            tip = (base[0] + way[0] * high, base[1] + way[1] * high)
        new = blade(back, base, tip, spine if whole else ahead, 1.5 if small else 2.0 if whole else 1.65)
        for p, c in new.items():
            if p not in body:
                out[p] = c
        off = unit(*less(tip, base))
        m["fin"] = max(new, key=lambda p: dot(less(p, base), off), default=m["fin"])

    head = [p for p in body if abs(dot(less(p, m["melon"]), side)) < 5 and math.dist(p, m["melon"]) < 9]
    if head:
        tip = max(dot(less(p, m["melon"]), ahead) for p in head)
        low = dot(less(m["beak"], m["melon"]), side) * 0.7
        m["beak"] = tuple(m["melon"][i] + ahead[i] * tip + side[i] * low for i in (0, 1))
        m["gift"] = tuple(m["beak"][i] + ahead[i] * 3 for i in (0, 1))
    return art.trim(art.frame(out)), m


def swift(marks, frames):
    """The orca's simulation: the dolphin's, with what depends on its drawings."""
    ends = ["[%d, %d]" % (top, top + len(grid) - 1) for _, top, grid in frames]
    return f'''/// Pixel orca's simulation: the dolphin's performance (IslandPixelDolphinSim) in an orca's skin. It hunts by
/// sound with its pod, and the answer is the pearl it leaps with. Only what depends on the drawings is
/// here. app/scripts/animals/orca.py draws them and writes this file, so change that and run it again.
final class IslandPixelOrcaSim: IslandPixelDolphinSim {{
    override class var dress: Dress {{ orca }}
    private static let orca = Dress(marksAt: [
{indent(art.words(marks, 20))}
    ], reach: [
{indent(art.words(ends, 12))}
    ])
}}
'''


def indent(text):
    return "\n".join("        " + line for line in text.splitlines())


def metal(frames, names):
    colors = {
        # Deep side to lit side: black, saddle, white, fins, far or under water. Night, noon, dusk.
        "night": ["0b1322 111c31 1a2a46 2b4568 4f769b", "2f3c50 3f4e62 55667b 6f8196 8fa1b4",
                  "7f97b0 b2c4d4 dbe5ec f1f6f8 ffffff", "0d1729 14223a 1d3050 30507a 5d86ab",
                  "081222 0c1a2e 12243c 1a304c 24405f"],
        "noon": ["0d1826 142436 1d3349 335672 6d9ab6", "41505f 54656f 6d7f8c 8c9da9 b0c0c9",
                 "9fb4c2 cbd9e1 ecf2f4 fafcfb ffffff", "101d2e 182b40 233e58 3d6684 7aa8c2",
                 "0a1a28 0f2637 163448 1f465c 2a5a72"],
        "dusk": ["161a33 1f2645 2a3459 4a5278 8b7897", "473f5d 5a506c 756a83 94859a b9a5ae",
                 "93849f c4aebb ecd3cb faeadd fff6e8", "191e3a 232c4e 303e66 545f86 a08aa0",
                 "10142f 171e42 1f2b55 293a66 344c78"],
    }
    lines = [", ".join("0x" + c for c in row.split()) for hour in ("night", "noon", "dusk") for row in colors[hour]]
    return f'''// Pixel orca: the dolphin's shader (IslandPixelDolphin.metal) with an orca's drawings and colors.
// app/scripts/animals/orca.py draws it over the dolphin's frames and writes this file, so change that
// and run it again.
#include <metal_stdlib>
using namespace metal;

#define PIXEL_DRESS
#define islandPixelDolphin islandPixelOrca
#define islandPixelDolphinTalk islandPixelOrcaTalk

{art.write_dolphin(frames, names)}
/// The coat at night, noon and dusk, sRGB: black, the grey saddle, white, fins, and far or under water,
/// each from its deep side to its lit one.
constant uint pd_coats[75] = {{
    {(","+chr(10)+"    ").join(lines)}
}};
/// The drawn marks, 1 to 8 as in pd_px, and the slick glint last.
constant uint pd_marks[10] = {{ 0x000000, 0xffffff, 0x04070e, 0x0a1220, 0x6e2f48, 0xd4838c, 0x2b4568, 0x02050b, 0x4a6a8c, 0xe8f6ff }};

#include "IslandPixelDolphin.metal"
'''


SHOW = {BLACK: (34, 48, 76), SADDLE: (120, 132, 150), WHITE: (240, 244, 248), FIN: (44, 62, 98), FAR: (24, 34, 54)}


def shown(_, c):
    if c < 16:
        return {1: (255, 255, 255), 2: (0, 0, 0), 4: (110, 46, 72), 5: (212, 131, 140), 8: (120, 150, 180)}.get(c, (10, 16, 28))
    lean, facing = (c - 16) % 48 // 12, (c - 16) % 12
    k = 1 + (0.32 * lean if facing in (1, 2, 3, 4, 5) else -0.16 * lean)
    return tuple(min(255, int(v * k)) for v in SHOW[coat(c)])


def main():
    frames, names = art.read_dolphin()
    at = art.swift_numbers("IslandPixelDolphinSim.swift", "marksAt")
    drawn, marks = [], []
    for n, f in enumerate(frames):
        m = {k: (at[n * 20 + 2 * i] / 2, at[n * 20 + 2 * i + 1] / 2) for i, k in enumerate(MARKS)}
        new, m = draw(f, m, names[n].startswith("pod"), not UPRIGHT.fullmatch(names[n]))
        drawn.append(new)
        marks += [max(-128, min(127, round(v * 2))) for k in MARKS for v in m[k]]
    (art.WORLD / "IslandPixelOrca.metal").write_text(metal(drawn, names))
    (art.WORLD / "IslandPixelOrcaSim.swift").write_text(swift(marks, drawn))
    if len(sys.argv) > 1:
        only = [30, 33, 36, 55, 0, 65, 108, 115, 118, 120, 123, 126, 131, 140, 144, 146, 151, 155, 159, 161, 165, 170, 175, 178,
                184, 188, 189, 194, 199, 202, 212, 216, 229, 235]
        art.sheet(drawn, shown, sys.argv[1], columns=6, cell=(72, 56), zoom=5, only=only)


if __name__ == "__main__":
    main()
