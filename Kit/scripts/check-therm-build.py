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

    expected = {"Kit.framework", "CPU.framework", "GPU.framework", "RAM.framework", "Disk.framework", "Net.framework", "Sensors.framework", "Battery.framework"}
    frameworks = {path.name for path in (app / "Contents/Frameworks").glob("*.framework")}
    require(frameworks == expected, "only local monitoring frameworks are embedded")
    for directory in ["PlugIns", "Library", "Helpers"]:
        path = app / "Contents" / directory
        require(not path.exists() or not any(path.rglob("*")), f"no embedded excluded products: {directory}")
    resources = app / "Contents/Resources"
    require(not any(resources.glob("*.sh")) and not (resources / "smc").exists(), "no updater/install/control executables")
    require("ThermWidgetSuite" not in info, "no desktop-widget preferences suite")
    require(read_plist(ROOT / "Stats/Supporting Files/Stats.entitlements") == {}, "no inherited app-group/location entitlements")

    import subprocess
    binaries = [app / "Contents/Frameworks" / name / name.removesuffix(".framework")
                for name in sorted(frameworks)]
    binaries.extend(path for path in (app / "Contents/MacOS").iterdir() if path.is_file())
    for binary in binaries:
        symbols = subprocess.check_output(["nm", "-j", str(binary)], text=True)
        for excluded in ["SystemStats", "MQTTManager", "SMCHelper", "ConnectivityReader", "Reachability", "setFanSpeed", "setFanMode", "resetFanControl"]:
            require(excluded not in symbols, f"no {excluded} symbols in {binary.parent.name}")
        demangled = subprocess.check_output(["xcrun", "swift-demangle"], input=symbols, text=True)
        require(".SMC.write(" not in demangled, f"no SMC write entry point in {binary.parent.name}")
        require("URLSession" not in symbols and "CLLocationManager" not in symbols,
                f"no network-client/location symbols in {binary.parent.name}")

    for source, name in [("LICENSE", "Stats-MIT.txt"), ("Kit/lldb/LICENSE.txt", "LevelDB-BSD.txt"),
                         ("Kit/lldb/Snappy-LICENSE.txt", "Snappy-BSD.txt")]:
        require((app / "Contents/Resources/Licenses" / name).read_bytes() == (ROOT / source).read_bytes(),
                f"bundled attribution: {name}")
    print("Therm build identity verified. No application or helper was launched.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, help="Path to the built Therm.app")
    verify(parser.parse_args().app)
