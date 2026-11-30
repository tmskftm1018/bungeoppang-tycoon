"""Build the integrated V4 place (A + B + C) from Git-tracked scripts.

- Workspace: 50-player map from the shared world layout blueprint
- Lighting: copied from C's Studio place
- src/shared -> ReplicatedStorage/TycoonShared
- src/server -> ServerScriptService/TycoonServer   (Bootstrap + Economy + Growth + World)
- src/client -> StarterPlayer/StarterPlayerScripts/TycoonClient
No test harness is included, so the real Growth/World services are used.

Run from the repo root:  python tools/build_place.py [output.rbxlx]
"""
import copy
import math
import sys
from build_world import parts_for, property
from itertools import count
from pathlib import Path
from xml.etree import ElementTree as xml

ROOT = Path(__file__).resolve().parents[1]
C_PLACE = ROOT / "places" / "BungeoppangTycoon_V4_C_Playable.rbxlx"
DEFAULT_OUT = ROOT / "BungeoppangTycoon_V4_Integrated.rbxlx"
REFS = count(1)


def add_item(parent, kind, name):
    item = xml.SubElement(parent, "Item", {"class": kind, "referent": f"INT{next(REFS)}"})
    props = xml.SubElement(item, "Properties")
    xml.SubElement(props, "string", {"name": "Name"}).text = name
    return item, props


def script(parent, name, kind, path):
    _, props = add_item(parent, kind, name)
    xml.SubElement(props, "ProtectedString", {"name": "Source"}).text = path.read_text(encoding="utf-8")


def source_tree(parent, directory):
    for child in sorted(directory.iterdir()):
        if child.is_dir():
            folder, _ = add_item(parent, "Folder", child.name)
            source_tree(folder, child)
        elif child.name.endswith(".server.luau"):
            script(parent, child.name[: -len(".server.luau")], "Script", child)
        elif child.name.endswith(".local.luau"):
            script(parent, child.name[: -len(".local.luau")], "LocalScript", child)
        elif child.suffix == ".luau":
            script(parent, child.stem, "ModuleScript", child)


def add_overview_camera(workspace, workspace_props):
    camera, props = add_item(workspace, "Camera", "Camera")
    height, distance = 550, 225
    length = math.hypot(height, distance)
    rise, run = height / length, distance / length
    pose = xml.SubElement(props, "CoordinateFrame", {"name": "CFrame"})
    axes = {"X": 0, "Y": height, "Z": distance}
    rotation = {"R00": 1, "R11": run, "R12": rise, "R21": -rise, "R22": run}
    for key, value in {**axes, **{f"R{i}{j}": rotation.get(f"R{i}{j}", 0) for i in range(3) for j in range(3)}}.items():
        xml.SubElement(pose, key).text = str(value)
    property(workspace_props, "Ref", "CurrentCamera", camera.get("referent"))


def build(output):
    c_root = xml.parse(C_PLACE).getroot()
    place = xml.Element("roblox", {"version": "4"})
    for service in c_root.findall("Item"):
        if service.get("class") == "Lighting":
            place.append(copy.deepcopy(service))

    workspace, props = add_item(place, "Workspace", "Workspace")
    property(props, "bool", "StreamingEnabled", "true")
    property(props, "int", "StreamingMinRadius", 64)
    property(props, "int", "StreamingTargetRadius", 192)
    property(props, "token", "StreamingIntegrityMode", 2)
    parts_for(workspace, add_item, ROOT / "src/server/World/Layout.luau")
    add_overview_camera(workspace, props)

    shared_service, _ = add_item(place, "ReplicatedStorage", "ReplicatedStorage")
    shared, _ = add_item(shared_service, "Folder", "TycoonShared")
    source_tree(shared, ROOT / "src" / "shared")

    server_service, _ = add_item(place, "ServerScriptService", "ServerScriptService")
    server, _ = add_item(server_service, "Folder", "TycoonServer")
    source_tree(server, ROOT / "src" / "server")

    starter, _ = add_item(place, "StarterPlayer", "StarterPlayer")
    starter_scripts, _ = add_item(starter, "StarterPlayerScripts", "StarterPlayerScripts")
    client, _ = add_item(starter_scripts, "Folder", "TycoonClient")
    source_tree(client, ROOT / "src" / "client")

    xml.indent(place, space="  ")
    xml.ElementTree(place).write(output, encoding="utf-8", xml_declaration=True)
    print(f"wrote {output} ({output.stat().st_size} bytes)")


if __name__ == "__main__":
    build(Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_OUT)
