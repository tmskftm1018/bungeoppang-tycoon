"""Build GrowthB_TestPlace.rbxlx from src/server/Growth + tests/B.

ServerScriptService/TycoonServer/Growth/*   <- src/server/Growth/*.luau (ModuleScript)
ServerScriptService/GrowthTests/             <- tests/B (Studio test runner, test-only)

Run from the repo root:  python tests/B/build_rbxlx.py
"""
import re
import sys
from pathlib import Path
from xml.sax.saxutils import escape

ROOT = Path(__file__).resolve().parents[2]
GROWTH = ROOT / "src" / "server" / "Growth"
TESTS = ROOT / "tests" / "B"
OUT = ROOT / "GrowthB_TestPlace.rbxlx"

_ref = 0


def ref():
    global _ref
    _ref += 1
    return f"RBX{_ref:08X}"


def cdata(text):
    return "<![CDATA[" + text.replace("]]>", "]]]]><![CDATA[>") + "]]>"


def item(cls, name, children="", source=None):
    props = f'<string name="Name">{escape(name)}</string>'
    if source is not None:
        props += f'<ProtectedString name="Source">{cdata(source)}</ProtectedString>'
        if cls == "Script":
            props += '<bool name="Disabled">false</bool>'
    return f'<Item class="{cls}" referent="{ref()}"><Properties>{props}</Properties>{children}</Item>'


def to_roblox_requires(src):
    # require("./x") -> require(script.Parent.x)
    return re.sub(r'require\("\./([A-Za-z_][A-Za-z0-9_]*)"\)', r"require(script.Parent.\1)", src)


def main():
    growth_modules = "".join(
        item("ModuleScript", p.stem, source=p.read_text(encoding="utf-8"))
        for p in sorted(GROWTH.glob("*.luau"))
    )
    growth = item("Folder", "Growth", growth_modules)
    tycoon_server = item("Folder", "TycoonServer", growth)

    test_children = []
    for name in ["harness", "fakes", "spec_workers", "spec_raids", "spec_luck_quests"]:
        src = to_roblox_requires((TESTS / f"{name}.luau").read_text(encoding="utf-8"))
        test_children.append(item("ModuleScript", name, source=src))
    test_children.append(
        item("ModuleScript", "loader", source=(TESTS / "loader_roblox.luau").read_text(encoding="utf-8"))
    )
    run = to_roblox_requires((TESTS / "run.luau").read_text(encoding="utf-8"))
    run = run.replace('local process = require("@lune/process")\n', "")
    run = run.replace(
        "process.exit(failed == 0 and 0 or 1)",
        'if failed > 0 then warn(string.format("[GrowthTests] %d FAILED", failed)) else print("[GrowthTests] ALL PASSED") end',
    )
    if "process" in run or "@lune" in run:
        sys.exit("run.luau still references Lune APIs")
    test_children.append(item("Script", "RunGrowthTests", source=run))
    tests_folder = item("Folder", "GrowthTests", "".join(test_children))

    sss = (
        f'<Item class="ServerScriptService" referent="{ref()}"><Properties>'
        '<string name="Name">ServerScriptService</string></Properties>'
        f"{tycoon_server}{tests_folder}</Item>"
    )
    xml = f'<roblox xmlns:xmime="http://www.w3.org/2005/05/xmlmime" version="4">{sss}</roblox>'
    OUT.write_text(xml, encoding="utf-8")
    print(f"wrote {OUT.name} ({OUT.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
