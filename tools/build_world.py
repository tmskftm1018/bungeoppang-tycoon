"""Emit the edit-mode scene from the World/Layout.luau blueprint."""

import re
from pathlib import Path
from xml.etree import ElementTree as xml


def property(props, kind, name, value):
    result = xml.SubElement(props, kind, {"name": name})
    result.text = str(value)
    return result


def parts_for(workspace, add_item, layout_path):
    source = Path(layout_path).read_text(encoding="utf-8")

    def rows(name):
        data = re.search(rf"local {name} = \[=\[\n(.*?)\n\]=\]", source, re.S).group(1)
        return [line.split("|") for line in data.splitlines()]

    def constant(name):
        return int(re.search(rf"Layout\.{name} = (\d+)", source).group(1))

    def rgb(value):
        return tuple(map(int, value.split(",")))

    def lerp(first, second, fraction):
        return tuple((a * (1 - fraction) + b * fraction) / 255 for a, b in zip(first, second))

    def color(value):
        return lerp(value, value, 0)

    def expanded(props, kind, name, values):
        result = xml.SubElement(props, kind, {"name": name})
        for tag, value in values.items():
            xml.SubElement(result, tag).text = str(value)

    def part(parent, name, center, size, tint, face=1, solid=True, hidden=False, kind="Part"):
        item, props = add_item(parent, kind, name)
        for prop, enabled in {"Anchored": True, "CanCollide": solid, "CanTouch": False, "CastShadow": False}.items():
            property(props, "bool", prop, str(enabled).lower())
        if hidden:
            property(props, "float", "Transparency", 1)
            property(props, "bool", "CanQuery", "false")
        if kind == "SpawnLocation":
            property(props, "float", "Duration", 0)
        axes = dict(zip("XYZ", center))
        rotation = {"R00": face, "R11": 1, "R22": face}
        expanded(props, "CoordinateFrame", "CFrame", {
            **axes, **{f"R{u}{v}": rotation.get(f"R{u}{v}", 0) for u in range(3) for v in range(3)}
        })
        expanded(props, "Vector3", "size", dict(zip("XYZ", size)))
        red, green, blue = (round(channel * 255) for channel in tint)
        property(props, "Color3uint8", "Color3uint8", (red << 16) + (green << 8) + blue)
        for surface in ("TopSurface", "BottomSurface"):
            property(props, "token", surface, 0)  # Smooth
        property(props, "token", "Material", 272)  # SmoothPlastic
        return item

    world, _ = add_item(workspace, "Folder", "TycoonWorld")
    add_item(world, "Folder", "Layout50")
    streets, _ = add_item(world, "Folder", "Streets")
    plaza, _ = add_item(world, "Folder", "Plaza")
    plots, _ = add_item(world, "Folder", "Plots")
    path_tint = color((182, 170, 149))

    for name, x, z, sx, sz, tint in rows("FLOORS"):
        y = {"Ground": -0.6, "CentralPlaza": 0.28}.get(name, 0.14)
        part(streets, name, (int(x), y, int(z)), (int(sx), 1 if name == "Ground" else 0.24, int(sz)), color(rgb(tint)))
    for name, _, x, z, tint in rows("KIOSKS"):
        part(plaza, name, (int(x), 2.9, int(z)), (12, 5, 9), color(rgb(tint)))

    part(plaza, "HomePortal", (0, 1.5, 38), (5, 3, 5), color((80, 148, 152)), solid=False)
    part(world, "PlazaSpawn", (0, 0.5, 0), (12, 1, 12), path_tint, solid=False, hidden=True, kind="SpawnLocation")
    plot_id = 0
    spacing, row_offset = constant("PLOT_SPACING"), constant("ROW_OFFSET")
    base_size, slot_count = constant("BASE_SIZE"), constant("SLOT_COUNT")
    for district, x, z, accent in rows("DISTRICTS"):
        x, z, accent = int(x), int(z), rgb(accent)
        tint = color(accent)
        part(streets, district + "_Lane", (x, 0.14, z), (218, 0.24, 30), lerp(accent, (255, 255, 255), 0.53))
        part(streets, district + "_Walk", (x + 110, 0.14, (z + (75 if z > 0 else -75)) / 2), (12, 0.24, 95), path_tint)
        part(streets, district + "_Sign", (x + 104, 2.5, z - 9), (3, 5, 2), tint)
        part(streets, district + "_Portal", (x + 96, 1.5, z + 8), (4, 3, 4), tint, solid=False)
        for col in (0, -1, 1, -2, 2):
            for side in (-1, 1):
                plot_id += 1
                plot, props = add_item(plots, "Model", f"plot_{plot_id}")
                px = x + col * spacing
                pz = z + side * row_offset

                def plot_part(name, offset, size, color, parent=plot, solid=True, hidden=False, toward_shop=False):
                    dx, dy, dz = offset
                    return part(parent, name, (px + dx * side, 0.5 + dy, pz + dz * side), size,
                                color, face=-side if toward_shop else side, solid=solid, hidden=hidden)

                base = plot_part("PlotBase", (0, 0, 0), (base_size, 1, base_size), lerp((225, 218, 192), accent, 0.18))
                property(props, "Ref", "PrimaryPart", base.get("referent"))
                property(props, "token", "ModelStreamingMode", 1)  # Atomic
                plot_part("FrontTrim", (0, 0.52, -18.25), (38, 0.12, 1.25), tint, solid=False)
                plot_part("SpawnPoint", (0, 3, -12), (4, 1, 4), tint, solid=False, hidden=True, toward_shop=True)
                plot_part("RecipeAnchor", (-14.5, 2.5, -8), (3, 4, 3), color((240, 175, 80)))
                plot_part("MaterialAnchor", (14.5, 2.5, -8), (3, 4, 3), color((120, 185, 115)))
                slots, _ = add_item(plot, "Folder", "BalloonSlots")
                for index in range(1, slot_count + 1):
                    plot_part(f"balloon_{index}", ((index - 2.5) * 6.5, 0.75, -15), (3, 0.5, 3),
                              color((235, 220, 150)), parent=slots, solid=False)

    assert plot_id == constant("CAPACITY")
