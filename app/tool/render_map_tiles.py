#!/usr/bin/env python3
"""Draws the app's offline map tiles from OpenStreetMap data, on this machine.

No tile server is used: the script reads Overpass API extracts (`out geom`
JSON) and paints dark-style 256 px tiles with Cairo.

    python3 tool/render_map_tiles.py OUT_DIR SOUTH WEST NORTH EAST DATA.json [MORE.json ...] [--preview]

Tiles are written as OUT_DIR/{z}_{x}_{y}.png for zoom 13..17, covering the
given bounds; --preview also saves one whole image per zoom next to OUT_DIR.
Needs pycairo and Pillow.
Map data (c) OpenStreetMap contributors, ODbL.
"""
import json
import math
import pathlib
import sys

import cairo
from PIL import Image

TILE = 256
ZOOMS = range(13, 18)

BG = (17, 20, 27)
GREEN = (19, 33, 30)
WATER = (17, 33, 56)
BUILDING = (27, 26, 46)
BUILDING_EDGE = (40, 40, 66)
RAIL = (70, 58, 84)
LABEL = (156, 168, 200)
LABEL_SOFT = (112, 122, 150)

# class -> (order, width in px at zoom 17, colour, first zoom shown)
ROADS = {
    "motorway": (9, 15, (86, 101, 142), 13),
    "trunk": (9, 15, (86, 101, 142), 13),
    "primary": (8, 13, (80, 95, 134), 13),
    "secondary": (7, 11, (70, 84, 118), 13),
    "tertiary": (6, 9, (60, 72, 102), 14),
    "unclassified": (5, 7, (48, 57, 82), 15),
    "residential": (5, 7, (48, 57, 82), 15),
    "living_street": (5, 6, (48, 57, 82), 15),
    "pedestrian": (4, 5, (44, 50, 72), 16),
    "service": (3, 3.5, (38, 45, 64), 16),
    "footway": (2, 1.4, (52, 60, 84), 17),
    "path": (2, 1.4, (52, 60, 84), 17),
    "cycleway": (2, 1.4, (52, 60, 84), 17),
    "steps": (2, 1.4, (52, 60, 84), 17),
}


def lon2x(lon, z):
    return (lon + 180.0) / 360.0 * (1 << z) * TILE


def lat2y(lat, z):
    r = math.radians(lat)
    return (1.0 - math.asinh(math.tan(r)) / math.pi) / 2.0 * (1 << z) * TILE


def rgb(ctx, colour):
    ctx.set_source_rgb(*(c / 255.0 for c in colour))


def road_class(tags):
    kind = tags.get("highway", "")
    return kind[:-5] if kind.endswith("_link") else kind


def stitch(ways):
    """Joins the outer or inner ways of a multipolygon into closed rings."""
    rings, open_lines = [], [list(w) for w in ways if len(w) >= 2]
    while open_lines:
        line = open_lines.pop()
        grown = True
        while line[0] != line[-1] and grown:
            grown = False
            for i, other in enumerate(open_lines):
                if other[0] == line[-1]:
                    line += other[1:]
                elif other[-1] == line[-1]:
                    line += other[-2::-1]
                elif other[-1] == line[0]:
                    line = other + line[1:]
                elif other[0] == line[0]:
                    line = other[::-1] + line[1:]
                else:
                    continue
                open_lines.pop(i)
                grown = True
                break
        rings.append(line)
    return rings


def load(paths):
    seen, areas_green, areas_water, buildings, rails, roads, waterways = set(), [], [], [], [], [], []
    for path in paths:
        for el in json.loads(pathlib.Path(path).read_text())["elements"]:
            key = (el["type"], el["id"])
            if key in seen:
                continue
            seen.add(key)
            tags = el.get("tags", {})
            name = tags.get("name", "")
            if el["type"] == "relation":
                outers = [[(p["lon"], p["lat"]) for p in m["geometry"]]
                          for m in el.get("members", []) if m.get("geometry") and m.get("role") != "inner"]
                inners = [[(p["lon"], p["lat"]) for p in m["geometry"]]
                          for m in el.get("members", []) if m.get("geometry") and m.get("role") == "inner"]
                rings = stitch(outers) + stitch(inners)
                (areas_water if tags.get("natural") == "water" else areas_green).append((rings, name))
                continue
            pts = [(p["lon"], p["lat"]) for p in el.get("geometry", [])]
            if len(pts) < 2:
                continue
            if "highway" in tags:
                kind = road_class(tags)
                if kind in ROADS and tags.get("area") != "yes":
                    roads.append((kind, pts, name))
            elif "building" in tags:
                buildings.append((pts, name))
            elif tags.get("natural") == "water":
                areas_water.append(([pts], name))
            elif "waterway" in tags:
                waterways.append(pts)
            elif "railway" in tags:
                if tags.get("tunnel") != "yes":
                    rails.append(pts)
            else:
                areas_green.append(([pts], name))
    return areas_green, areas_water, buildings, rails, roads, waterways


class Labels:
    """Places text and keeps labels from piling up."""

    def __init__(self, ctx):
        self.ctx = ctx
        self.placed = []  # (x, y, radius, text)

    def free(self, x, y, radius, text, same_name_gap):
        for px, py, pr, ptext in self.placed:
            d = math.hypot(px - x, py - y)
            if d < (pr + radius) * 0.9 or (ptext == text and d < same_name_gap):
                return False
        return True

    def draw(self, text, x, y, angle, colour, size, same_name_gap=520):
        ctx = self.ctx
        ctx.set_font_size(size)
        ext = ctx.text_extents(text)
        radius = ext.width / 2 + 6
        if not self.free(x, y, radius, text, same_name_gap):
            return False
        self.placed.append((x, y, radius, text))
        ctx.save()
        ctx.translate(x, y)
        ctx.rotate(angle)
        ctx.move_to(-ext.width / 2 - ext.x_bearing, size * 0.35)
        ctx.text_path(text)
        rgb(ctx, BG)
        ctx.set_line_width(3.2)
        ctx.set_line_join(cairo.LINE_JOIN_ROUND)
        ctx.stroke_preserve()
        rgb(ctx, colour)
        ctx.fill()
        ctx.restore()
        return True


def along(points, text_width):
    """Midpoint and direction of a polyline long enough to carry the text."""
    lengths = [math.hypot(b[0] - a[0], b[1] - a[1]) for a, b in zip(points, points[1:])]
    total = sum(lengths)
    if total < text_width * 1.25:
        return None
    walked, half = 0.0, total / 2
    for (a, b), seg in zip(zip(points, points[1:]), lengths):
        if walked + seg >= half and seg > 0:
            t = (half - walked) / seg
            angle = math.atan2(b[1] - a[1], b[0] - a[0])
            if angle > math.pi / 2:
                angle -= math.pi
            elif angle < -math.pi / 2:
                angle += math.pi
            return a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, angle
        walked += seg
    return None


def centroid(points):
    return sum(p[0] for p in points) / len(points), sum(p[1] for p in points) / len(points)


def extent(points):
    xs, ys = [p[0] for p in points], [p[1] for p in points]
    return max(xs) - min(xs), max(ys) - min(ys)


def render(z, bounds, data, out_dir):
    south, west, north, east = bounds
    areas_green, areas_water, buildings, rails, roads, waterways = data
    x0, x1 = int(lon2x(west, z) // TILE), int(lon2x(east, z) // TILE)
    y0, y1 = int(lat2y(north, z) // TILE), int(lat2y(south, z) // TILE)
    width, height = (x1 - x0 + 1) * TILE, (y1 - y0 + 1) * TILE
    surface = cairo.ImageSurface(cairo.FORMAT_RGB24, width, height)
    ctx = cairo.Context(surface)
    ctx.set_antialias(cairo.ANTIALIAS_BEST)
    ctx.select_font_face("DejaVu Sans", cairo.FONT_SLANT_NORMAL, cairo.FONT_WEIGHT_NORMAL)
    scale = 2.0 ** (z - 17)

    def px(pts):
        return [(lon2x(lon, z) - x0 * TILE, lat2y(lat, z) - y0 * TILE) for lon, lat in pts]

    def visible(pts, margin=40):
        xs, ys = [p[0] for p in pts], [p[1] for p in pts]
        return max(xs) > -margin and min(xs) < width + margin and max(ys) > -margin and min(ys) < height + margin

    def trace(pts, close=False):
        ctx.move_to(*pts[0])
        for p in pts[1:]:
            ctx.line_to(*p)
        if close:
            ctx.close_path()

    rgb(ctx, BG)
    ctx.paint()
    ctx.set_line_cap(cairo.LINE_CAP_ROUND)
    ctx.set_line_join(cairo.LINE_JOIN_ROUND)
    ctx.set_fill_rule(cairo.FILL_RULE_EVEN_ODD)

    area_labels = []
    for areas, colour, label_colour in ((areas_green, GREEN, (96, 138, 118)), (areas_water, WATER, (92, 128, 176))):
        for rings, name in areas:
            drawn = [px(r) for r in rings if len(r) >= 3]
            drawn = [r for r in drawn if visible(r)]
            if not drawn:
                continue
            for r in drawn:
                trace(r, close=True)
            rgb(ctx, colour)
            ctx.fill()
            biggest = max(drawn, key=lambda r: extent(r)[0] * extent(r)[1])
            if name and min(extent(biggest)) > 90:
                area_labels.append((name, centroid(biggest), label_colour))

    rgb(ctx, WATER)
    ctx.set_line_width(max(1.0, 4 * scale))
    for pts in waterways:
        p = px(pts)
        if visible(p):
            trace(p)
            ctx.stroke()

    building_labels = []
    if z >= 15:
        for pts, name in buildings:
            p = px(pts)
            if not visible(p) or len(p) < 3:
                continue
            trace(p, close=True)
            rgb(ctx, BUILDING)
            if z >= 16:
                ctx.fill_preserve()
                rgb(ctx, BUILDING_EDGE)
                ctx.set_line_width(0.7)
                ctx.stroke()
            else:
                ctx.fill()
            if name and z >= 16 and min(extent(p)) > 70:
                building_labels.append((name, centroid(p)))

    if z >= 14:
        rgb(ctx, RAIL)
        ctx.set_line_width(max(0.8, 2.2 * scale))
        ctx.set_dash([6, 4])
        for pts in rails:
            p = px(pts)
            if visible(p):
                trace(p)
                ctx.stroke()
        ctx.set_dash([])

    shown = [(ROADS[k], px(pts), name) for k, pts, name in roads if z >= ROADS[k][3]]
    shown = [r for r in shown if visible(r[1])]
    shown.sort(key=lambda r: r[0][0])

    def road_width(spec):
        return max(0.9 if spec[0] >= 5 else 0.6, spec[1] * scale)

    for spec, p, _ in shown:  # dark edge, so that crossings read cleanly
        if spec[0] >= 3 and road_width(spec) >= 2.5:
            rgb(ctx, BG)
            ctx.set_line_width(road_width(spec) + 2.0)
            trace(p)
            ctx.stroke()
    for spec, p, _ in shown:
        rgb(ctx, spec[2])
        ctx.set_line_width(road_width(spec))
        if spec[0] == 2:
            ctx.set_dash([3, 3])
        trace(p)
        ctx.stroke()
        ctx.set_dash([])

    labels = Labels(ctx)
    if z >= 15:
        size = 10.5 if z == 15 else 11.5
        ctx.set_font_size(size)
        named = [(spec, p, name) for spec, p, name in shown if name and spec[0] >= (6 if z == 15 else 4)]
        named.sort(key=lambda r: (-r[0][0], -sum(math.hypot(b[0] - a[0], b[1] - a[1]) for a, b in zip(r[1], r[1][1:]))))
        for spec, p, name in named:
            spot = along(p, ctx.text_extents(name).width)
            if spot and 0 < spot[0] < width and 0 < spot[1] < height:
                labels.draw(name, spot[0], spot[1], spot[2], LABEL if spec[0] >= 6 else LABEL_SOFT, size)
    if z >= 14:
        for name, (cx, cy), colour in area_labels:
            labels.draw(name, cx, cy, 0, colour, 11 if z >= 15 else 10, same_name_gap=900)
    for name, (cx, cy) in building_labels:
        labels.draw(name, cx, cy, 0, LABEL_SOFT, 10, same_name_gap=900)

    surface.flush()
    image = Image.frombuffer("RGBA", (width, height), bytes(surface.get_data()), "raw", "BGRA", 0, 1).convert("RGB")
    count = 0
    for tx in range(x0, x1 + 1):
        for ty in range(y0, y1 + 1):
            box = ((tx - x0) * TILE, (ty - y0) * TILE, (tx - x0 + 1) * TILE, (ty - y0 + 1) * TILE)
            tile = image.crop(box).quantize(colors=96, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
            tile.save(out_dir / f"{z}_{tx}_{ty}.png", optimize=True)
            count += 1
    return image, count


def main():
    args = [a for a in sys.argv[1:] if a != "--preview"]
    preview = "--preview" in sys.argv
    if len(args) < 6:
        sys.exit(__doc__)
    out_dir = pathlib.Path(args[0])
    bounds = tuple(float(v) for v in args[1:5])
    out_dir.mkdir(parents=True, exist_ok=True)
    data = load(args[5:])
    total = 0
    for z in ZOOMS:
        image, count = render(z, bounds, data, out_dir)
        total += count
        if preview:
            image.save(out_dir.parent / f"preview_z{z}.png")
    print(f"{total} tiles in {out_dir}")


if __name__ == "__main__":
    main()
