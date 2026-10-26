#!/usr/bin/env python3
"""Inspect a Therm build for identity isolation without launching it."""

import argparse
from pathlib import Path
import plistlib


ROOT = Path(__file__).resolve().parents[2]
BUNDLE_ID = "com.kidusshun.Therm"


def read_plist(path: Path) -> dict:
    with path.open("rb") as source:
        return plistlib.load(source)


def require(condition: bool, description: str) -> None:
    if not condition:
        raise SystemExit(f"FAIL: {description}")
    print(f"PASS: {description}")


def verify(app: Path) -> None:
    info = read_plist(app / "Contents/Info.plist")
    require(info["CFBundleIdentifier"] == BUNDLE_ID, "app bundle identifier")
    require(info["CFBundleName"] == "Therm", "app product name")
    require(info["CFBundleDisplayName"] == "Therm", "app display name")
    require(info["CFBundleExecutable"] == "Therm", "app executable name")
    require(info["LSMinimumSystemVersion"] == "15.0", "macOS 15 minimum")
    require((app / "Contents/MacOS/Therm").is_file(), "Therm executable exists")
    require("SMPrivilegedExecutables" not in info, "no inherited legacy helper authorization")

    for path in sorted((app / "Contents").rglob("Info.plist")):
        nested = read_plist(path)
        identifier = nested.get("CFBundleIdentifier", "")
        if identifier:
            require(identifier == BUNDLE_ID or identifier.startswith(BUNDLE_ID + "."),
                    f"isolated bundle: {path.relative_to(app)}")
        require("TeamId" not in nested, f"no upstream team metadata: {path.relative_to(app)}")

    widget_info = read_plist(app / "Contents/PlugIns/WidgetsExtension.appex/Contents/Info.plist")
    for key in ["CFBundleVersion", "CFBundleShortVersionString"]:
        require(info[key] == widget_info[key], f"app and widget versions match: {key}")
    suite = info["ThermWidgetSuite"]
    require(suite == widget_info["ThermWidgetSuite"], "app and widget use the same preferences suite")
    require(suite.endswith(BUNDLE_ID + ".widgets") and "$" not in suite,
            "widget suite is resolved and belongs to Therm")
    for relative in ["Stats/Supporting Files/Stats.entitlements", "Widgets/Supporting Files/Widgets.entitlements"]:
        groups = read_plist(ROOT / relative)["com.apple.security.application-groups"]
        require(groups == ["$(TeamIdentifierPrefix)" + BUNDLE_ID + ".widgets"],
                f"matching app-group entitlement: {relative}")

    helper_id = BUNDLE_ID + ".SMC.Helper"
    daemon = read_plist(app / f"Contents/Library/LaunchDaemons/{helper_id}.plist")
    require(daemon["Label"] == helper_id and daemon["MachServices"] == {helper_id: True},
            "helper has its own launchd/Mach service")
    require(daemon["AssociatedBundleIdentifiers"] == [BUNDLE_ID], "helper belongs only to Therm")
    require((app / daemon["BundleProgram"]).is_file(), "renamed embedded helper exists")
    helper_info = read_plist(ROOT / "SMC/Helper/Info.plist")
    require(helper_info["CFBundleIdentifier"] == helper_id and "SMAuthorizedClients" not in helper_info,
            "legacy helper metadata grants no upstream signing authority")

    for source, name in [("LICENSE", "Stats-MIT.txt"), ("Kit/lldb/LICENSE.txt", "LevelDB-BSD.txt"),
                         ("Kit/lldb/Snappy-LICENSE.txt", "Snappy-BSD.txt")]:
        require((app / "Contents/Resources/Licenses" / name).read_bytes() == (ROOT / source).read_bytes(),
                f"bundled attribution: {name}")
    print("Therm build identity verified. No application or helper was launched.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, help="Path to the built Therm.app")
    verify(parser.parse_args().app)
