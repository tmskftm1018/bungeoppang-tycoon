"""Build the local Studio test place from Git-tracked scripts."""
from argparse import ArgumentParser
from itertools import count
from pathlib import Path
from xml.etree import ElementTree as xml

ROOT = Path(__file__).resolve().parents[2]
REFERENTS = count(1)


def add_item(parent, kind, name):
    item = xml.SubElement(parent, "Item", {"class": kind, "referent": f"RBX{next(REFERENTS)}"})
    properties = xml.SubElement(item, "Properties")
    xml.SubElement(properties, "string", {"name": "Name"}).text = name
    return item, properties


def script(parent, name, kind, source):
    _, properties = add_item(parent, kind, name)
    xml.SubElement(properties, "ProtectedString", {"name": "Source"}).text = source.read_text(encoding="utf-8")


def source_tree(parent, directory):
    for child in sorted(directory.iterdir()):
        if child.is_dir():
            folder, _ = add_item(parent, "Folder", child.name)
            source_tree(folder, child)
        elif child.name.endswith(".server.luau"):
            script(parent, child.name.removesuffix(".server.luau"), "Script", child)
        elif child.suffix == ".luau":
            script(parent, child.stem, "ModuleScript", child)


def vector(properties, property_name, values):
    node = xml.SubElement(properties, "Vector3", {"name": property_name})
    for axis, value in zip("XYZ", values, strict=True):
        xml.SubElement(node, axis).text = str(value)


def geometry(parent, kind, name, position, size, color):
    _, properties = add_item(parent, kind, name)
    xml.SubElement(properties, "bool", {"name": "Anchored"}).text = "true"
    vector(properties, "Size", size)
    frame = xml.SubElement(properties, "CoordinateFrame", {"name": "CFrame"})
    values = dict(zip("XYZ", position, strict=True))
    values.update({f"R{row}{column}": int(row == column) for row in range(3) for column in range(3)})
    for key, value in values.items():
        xml.SubElement(frame, key).text = str(value)
    r, g, b = color
    xml.SubElement(properties, "Color3uint8", {"name": "Color3uint8"}).text = str(
        (255 << 24) | (r << 16) | (g << 8) | b
    )


def build(output):
    place = xml.Element("roblox", {"version": "4"})
    xml.SubElement(place, "External").text = "null"
    xml.SubElement(place, "External").text = "nil"
    world, _ = add_item(place, "Workspace", "Workspace")
    geometry(world, "Part", "TestPlaza", (0, -1, 0), (180, 2, 180), (93, 89, 74))
    geometry(world, "SpawnLocation", "TestSpawn", (0, 0.12, 14), (8, 0.24, 8), (212, 169, 107))
    shared_service, _ = add_item(place, "ReplicatedStorage", "ReplicatedStorage")
    shared, _ = add_item(shared_service, "Folder", "TycoonShared")
    source_tree(shared, ROOT / "src/shared")
    server_service, _ = add_item(place, "ServerScriptService", "ServerScriptService")
    server, _ = add_item(server_service, "Folder", "TycoonServer")
    source_tree(server, ROOT / "src/server")
    storage, _ = add_item(place, "ServerStorage", "ServerStorage")
    script(storage, "TycoonAStudioHarness", "ModuleScript", ROOT / "tests/A/StudioHarness.luau")
    starter, _ = add_item(place, "StarterPlayer", "StarterPlayer")
    starter_scripts, _ = add_item(starter, "StarterPlayerScripts", "StarterPlayerScripts")
    client, _ = add_item(starter_scripts, "Folder", "TycoonClient")
    script(client, "ADevelopmentHud", "LocalScript", ROOT / "tests/A/StudioClient.local.luau")
    output.parent.mkdir(parents=True, exist_ok=True)
    xml.indent(place, space="  ")
    xml.ElementTree(place).write(output, encoding="utf-8", xml_declaration=True)


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    build(parser.parse_args().output)
