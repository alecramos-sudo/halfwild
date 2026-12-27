"""Draws the piglet over the corgi's frames, so it bounds, pounces and flops the way the corgi does.

The corgi is two layers, 103 bodies and 32 heads. The bodies are kept as poses: shorter, rounder and pink,
on little hooves, with a tail that curls. The heads are drawn here. The paws stay where they were, so
none slides. Run it from anywhere:

    uv run --with pillow app/scripts/animals/piglet.py          writes the drawings into the app
    uv run --with pillow app/scripts/animals/piglet.py out.png  and a sheet of them to look at
"""
import math
import sys

import art

BODIES = 103
# How much shorter it is: what's behind its middle comes forward, and what's ahead comes back.
REAR, FORE = 4, 4
# How deep its body is from its back to its belly, art pixels. What's under that is legs.
THICK = 13
# The hop that turns it round is seen from its end, and is no longer than it is wide.
TURN = range(34, 40)

# Codes, a body's and a head's (the top of IslandPixelCorgi.metal). A body's 7 is a hoof here, and its 13 a far one.
RIM, HOOF, FAR_HOOF = 15, 7, 13
H_RIM, DARK, GLINT, EAR_DEEP, EAR, TONGUE, SNOUT = 9, 10, 11, 12, 13, 14, 15


# MARK: The bodies

def hooves(px, codes, hoof):
    """The ends of the legs in these codes, two pixels deep."""
    left = {p for p, c in px.items() if c in codes}
    while left:
        todo, leg = [left.pop()], set()
        while todo:
            p = todo.pop()
            leg.add(p)
            for dx in (-1, 0, 1):
                for dy in (-1, 0, 1):
                    q = (p[0] + dx, p[1] + dy)
                    if q in left:
                        left.remove(q)
                        todo.append(q)
        if len(leg) < 4:
            continue
        end = max(leg, key=lambda p: p[1] + 0.55 * abs(p[0]))
        for p in leg:
            if p[1] >= end[1] - 1 and abs(p[0] - end[0]) <= 4 or math.dist(p, end) < 1.8:
                px[p] = hoof


def body(frame, n):
    px = art.pixels(frame)
    turning = n in TURN
    hooves(px, {7, 8, 9, 10}, HOOF)
    hooves(px, {13, 14}, FAR_HOOF)
    # What was white is pink.
    pink = {8: 3, 9: 4, 10: 5, 14: 12}
    px = {p: pink.get(c, c) for p, c in px.items()}

    # Shorter: the two halves meet in the middle. The near half of what overlaps wins.
    if not turning:
        new = {}
        for (x, y), c in sorted(px.items(), key=lambda i: (i[1] in (11, 12, FAR_HOOF), abs(i[0][0]))):
            q = (x + REAR if x < 0 else x - FORE, y)
            if q not in new or new[q] in (11, 12, FAR_HOOF):
                new[q] = c
        px = new

    # Rounder: a fuller back, and a belly that nearly touches the ground.
    coat = {p for p, c in px.items() if c in (1, 2, 3, 4, 5, 6, RIM)}
    ys = sorted(y for _, y in coat)
    middle = ys[len(ys) // 2]
    columns = {}
    for x, y in coat:
        columns.setdefault(x, []).append(y)
    left, right = min(columns), max(columns)
    centre, half = (left + right) / 2, (right - left) / 2 + 0.5
    for x, rows in columns.items():
        u = (x - centre) / half
        k = math.sqrt(max(1 - u * u, 0))
        top = min(rows)
        up, down = round((1.4 if turning else 2.2) * k), round((1.0 if turning else 1.8) * k)
        # The belly's own foot, not a leg's.
        run = top
        while run + 1 in rows or (x, run + 1) in px and px[x, run + 1] not in (HOOF, FAR_HOOF, 11, 12) and run < middle + 3:
            run += 1
        for i in range(1, up + 1):
            px[x, top - i] = RIM if i == up else 6
        if up and px.get((x, top)) == RIM:
            px[x, top] = 6
        for i in range(1, down + 1):
            q = (x, run + i)
            if q[1] < -1 and px.get(q, 11) in (11, 12, FAR_HOOF):
                px[q] = 3 if i < down else 2

    # Smooth skin where the corgi has fur: lit from above, and its near legs a shade apart from its belly.
    skin = (1, 2, 3, 4, 5, 6, RIM)
    tops = {}
    for (x, y), c in px.items():
        if c in skin:
            tops[x] = min(tops.get(x, 99), y)
    for (x, y), c in list(px.items()):
        if c not in skin:
            continue
        down, u = y - tops[x], (x - centre) / half
        if down < THICK:
            v = down / THICK + 0.22 * max(0.0, -u - 0.55)
            px[x, y] = RIM if down == 0 else 6 if v < 0.24 else 5 if v < 0.46 else 4 if v < 0.72 else 3 if v < 0.9 else 2
        else:
            px[x, y] = 3 if px.get((x - 1, y), 0) in (0, 11, 12) else 4

    # Its tail: one small curl on the rump.
    if not turning:
        deep = {}
        for (x, y), c in px.items():
            if c in skin:
                deep[x] = max(deep.get(x, -99), y)
        # The first column that is body and not a leg stretched out behind.
        x = min((x for x in tops if deep[x] - tops[x] >= 6), default=left)
        y = tops[x] + 2
        for dx, dy, c in [(-1, 0, 4), (-2, 0, 5), (-3, -1, 5), (-3, -2, RIM), (-2, -3, RIM), (-1, -2, 5)]:
            px.setdefault((x + dx, y + dy), c)
    return art.trim(art.frame(px))


# MARK: The heads

def inside(p, points):
    """In a polygon whose corners go round one way or the other."""
    signs = []
    for a, b in zip(points, points[1:] + points[:1]):
        signs.append((b[0] - a[0]) * (p[1] - a[1]) - (b[1] - a[1]) * (p[0] - a[0]))
    return all(s >= -0.35 for s in signs) or all(s <= 0.35 for s in signs)


def head(near, far, eyes="open", mouth="shut", turn=0.0, view="side"):
    """near, far: where the ears' tips are, from the middle of the skull. turn: degrees, nose down."""
    cos, sin = math.cos(math.radians(turn)), math.sin(math.radians(turn))
    out = {}

    def place(x, y):
        return round(x * cos - y * sin), round(x * sin + y * cos)

    def fill(test):
        """Every pixel, asked in the head's own upright place."""
        for x in range(-17, 18):
            for y in range(-18, 14):
                code = test(x * cos + y * sin, -x * sin + y * cos)
                if code:
                    out[x, y] = code

    def ear(base, tip, back):
        a, b = base
        mid = ((a[0] + b[0]) / 2, (a[1] + b[1]) / 2)
        inner = [tuple(mid[i] + (q[i] - mid[i]) * 0.56 for i in (0, 1)) for q in (a, tip, b)]
        def test(x, y):
            if not inside((x, y), [a, tip, b]):
                return 0
            if back:
                return 2
            return EAR if inside((x, y), inner) else 4 if x < mid[0] else 3
        fill(test)

    wide, high = (7.6, 6.9) if view != "front" else (8.0, 6.9)
    if view == "side":
        snout, size, eye, second = (7.6, 1.6), (3.1, 3.2), (3, -1), None
        roots = [((0.8, -5.5), (5.4, -4.0)), ((-6.4, -3.0), (-0.2, -5.6))]
    elif view == "quarter":
        snout, size, eye, second = (4.4, 2.0), (3.5, 3.0), (-1, -1), (6, -1)
        roots = [((1.6, -5.8), (6.6, -3.0)), ((-6.6, -3.0), (-1.2, -5.8))]
    else:
        snout, size, eye, second = (0.0, 2.2), (3.5, 2.9), (-4, -1), (4, -1)
        roots = [((1.4, -5.8), (6.8, -3.0)), ((-6.8, -3.0), (-1.4, -5.8))]

    ear(roots[0], far, view == "side")
    def skull(x, y):
        r = (x / wide) ** 2 + (y / high) ** 2
        if r > 1:
            return 0
        light = -y / high * 0.8 + x / wide * 0.25
        if r > 0.76 and light > 0.35:
            return H_RIM
        return 4 if light > 0.05 else 3 if light > -0.42 else 2 if light > -0.72 else 1
    fill(skull)
    ear(roots[1], near, False)
    # A little color in its cheek.
    for x, y in ([(-1, 3), (0, 3)] if view == "side" else [(-3, 3), (-4, 3)] + ([(5, 3), (4, 3)] if view == "front" else [])):
        out[place(x, y)] = EAR

    if mouth != "shut":
        long = 3 if mouth == "wide" else 2
        x0 = snout[0] - 2.6
        for i in range(4):
            for j in range(long + 1):
                out[place(x0 + i, snout[1] + size[1] + j - 0.4)] = DARK if j == 0 or i == 0 else TONGUE
        for i in range(4):
            out[place(x0 + i, snout[1] + size[1] + long + 0.6)] = 2

    def nose(x, y):
        dx, dy = (x - snout[0]) / size[0], (y - snout[1]) / size[1]
        r = abs(dx) ** 2.6 + abs(dy) ** 2.6
        if r > 1:
            return 0
        if view == "side":
            # From the side it's a short barrel, and its flat end is what shows.
            return SNOUT if dx > 0.38 else 8 if dy < -0.35 else 7 if dy < 0.45 else 6
        return SNOUT if r < 0.62 else 8 if dy < 0 else 6
    fill(nose)
    for x, y in {"side": [(9, 1), (9, 2)], "quarter": [(4, 2), (6, 2), (4, 3), (6, 3)], "front": [(-1, 2), (1, 2), (-1, 3), (1, 3)]}[view]:
        out[place(x, y)] = DARK
    if mouth == "shut" and view == "side":
        for x, y in [(4, 5), (5, 5)]:
            out[place(x, y)] = 1

    for at in [eye] + ([second] if second else []):
        x, y = place(*at)
        if eyes == "open":
            for dx, dy in [(0, 0), (1, 0), (0, 1), (1, 1), (0, -1), (1, -1)]:
                out[x + dx, y + dy] = DARK
            out[x + 1, y - 1] = GLINT
        elif eyes == "half":
            for dx, dy in [(0, 0), (1, 0), (0, 1), (1, 1)]:
                out[x + dx, y + dy] = DARK
        else:
            for dx, dy in [(-1, 0), (0, 1), (1, 1), (2, 0)]:
                out[x + dx, y + dy] = DARK
    return art.frame(out)


UP, PERT, EASE, LEAN, BACK = ((-5.5, -10), (6, -10)), ((-4, -10.8), (6.5, -10.4)), ((-7, -9.5), (5, -10)), ((-8.3, -8.7), (3.5, -9.8)), ((-9.5, -7), (2, -9.4))
LOW, FLY, FLICK = ((-10.5, -4.5), (0.5, -9)), ((-10.3, -5.8), (0.5, -9)), ((-2, -10.4), (6, -10))
SLAPA, SLAPB = ((-7.5, -10.4), (8, -9.2)), ((-1.5, -10.4), (3, -10))
WAY, STRAIGHT = ((-8.6, -8.8), (9, -8.4)), ((-9.4, -8.2), (9.4, -8.2))


def heads():
    side = [head(*e) for e in (UP, PERT, EASE, LEAN, BACK, LOW, FLY, FLICK, SLAPA, SLAPB)]
    side += [head(*UP, eyes="half")]
    side += [head(*e, eyes="shut") for e in (UP, EASE, LEAN, SLAPA, SLAPB)]
    side += [head(*e, mouth="open") for e in (UP, FLICK, EASE)]
    side += [head(*UP, mouth="wide"), head(*UP, eyes="half", mouth="open"), head(*UP, eyes="shut", mouth="open")]
    side += [head(*e, turn=20) for e in (UP, PERT, EASE)]
    ways = [head(*WAY, view="quarter"), head(*WAY, view="quarter", eyes="shut")]
    ways += [head(*WAY, view="quarter", turn=t) for t in (12, 24, -12, -24)]
    return side + ways + [head(*STRAIGHT, view="front")]


# MARK: Writing it down

def lab(rgb):
    r, g, b = (int(rgb[i:i + 2], 16) / 255 for i in (0, 2, 4))
    r, g, b = (c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in (r, g, b))
    l = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b) ** (1 / 3)
    m = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b) ** (1 / 3)
    s = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b) ** (1 / 3)
    return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)


# The coat (six), a hoof and the pale snout (three), the far legs (two), a far hoof, a far leg's end, the edge the
# sky lights, the dark of eye and mouth, the light in its eye, the inside of an ear (two), tongue, snout.
COLORS = ("a94d63 c4647a dd8193 ee9dab f8b8c0 fdd2d5  6e4252 e799a6 f7bfc5 ffdcdc  8f4459 a85a70 4f2f3e a85a70 "
          "ffe9e4 2b1420 ffffff c65f7c e88aa0 e4506f ee8a9c").split()


def hour(name, change):
    rows = ["float3(%.3f, %.3f, %.3f)" % change(*lab(c)) for c in COLORS]
    return f"constant float3 cg_fur{name}[21] = {{ {', '.join(rows)} }};"


def metal(frames):
    return f'''// Pixel piglet: the corgi's shader (IslandPixelCorgi.metal) with a piglet's drawings and colors.
// app/scripts/animals/piglet.py draws it over the corgi's frames and writes this file, so change that
// and run it again.
#include <metal_stdlib>
using namespace metal;

#define PIXEL_DRESS
#define islandPixelCorgi islandPixelPiglet
#define islandPixelCorgiTalk islandPixelPigletTalk

{art.write_corgi(frames)}
/// Its own colors, as the corgi's go: the coat (six), a hoof and the pale of the snout (three), the far
/// legs (four), the edge the sky lights, then the dark of eye and mouth, the light in its eye, the inside
/// of an ear (two), tongue, snout. OKLAB, by hour.
{hour("Noon", lambda l, a, b: (l, a, b))}
{hour("Dusk", lambda l, a, b: (l * 0.95, a * 1.05 + 0.012, b + 0.018))}
{hour("Night", lambda l, a, b: (l * 0.88, a * 0.84, b - 0.030))}

#include "IslandPixelCorgi.metal"
'''


def swift(neck, nose):
    def numbers(v):
        return "\n".join("        " + line for line in art.words(v, 26).splitlines())
    return f'''/// Pixel piglet's simulation: the corgi's performance (IslandPixelCorgiSim) in a very small pig's skin. It
/// bounds through the dandelions, and the answer has it flat on its belly with a seed on its snout. Only
/// what depends on the drawings is here. app/scripts/animals/piglet.py draws them and writes this file, so
/// change that and run it again.
final class IslandPixelPigletSim: IslandPixelCorgiSim {{
    override class var dress: Dress {{ piglet }}
    private static let piglet = Dress(neck: [
{numbers(neck)}
    ], nose: [
{numbers(nose)}
    ])
}}
'''


def main():
    frames = art.read_corgi()
    neck = [int(v) for v in art.swift_numbers("IslandPixelCorgiSim.swift", "neck")]
    for n in range(BODIES):
        if n not in TURN:
            neck[n * 2] -= FORE
        neck[n * 2 + 1] += 1
    nose = [10, 0] * 25 + [6, 2] * 2 + [5, 3, 4, 4, 6, 0, 6, -1, 0, 2]
    drawn = [body(f, n) for n, f in enumerate(frames[:BODIES])] + heads()
    assert len(drawn) == len(frames) and len(nose) == 2 * (len(frames) - BODIES)
    (art.WORLD / "IslandPixelPiglet.metal").write_text(metal(drawn))
    (art.WORLD / "IslandPixelPigletSim.swift").write_text(swift(neck, nose))
    if len(sys.argv) > 1:
        colors = [tuple(int(c[i:i + 2], 16) for i in (0, 2, 4)) for c in COLORS]
        whole = []
        for n in range(BODIES):
            px = art.pixels(drawn[n])
            top = {(x + neck[n * 2], y + neck[n * 2 + 1]): -c for (x, y), c in art.pixels(drawn[BODIES + n % 32]).items()}
            whole.append(art.frame(px | top))
        def shown(_, c):
            k = -c
            return colors[c - 1] if c > 0 else colors[k + 1 if k < 9 else 14 if k == 9 else k + 5]
        art.sheet([(l, t + 14, g) for l, t, g in whole], shown, sys.argv[1], columns=12, cell=(52, 44), zoom=4)


if __name__ == "__main__":
    main()
