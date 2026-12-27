#!/usr/bin/env python3
"""Compile the existing SMC reader read-only and emit bounded hardware observations as JSON lines."""
from pathlib import Path
import argparse
import subprocess
import tempfile
ROOT = Path(__file__).resolve().parents[2]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--context", default="unspecified", help="Observed workload; does not start that workload")
parser.add_argument("--samples", type=int, choices=range(1, 31), default=3)
args = parser.parse_args()
with tempfile.TemporaryDirectory(prefix="therm-sensor-probe-") as directory:
    binary = Path(directory) / "probe"
    hid = Path(directory) / "hid.o"
    subprocess.run(["xcrun", "clang", "-fobjc-arc", "-c", str(ROOT / "Modules/Sensors/reader.m"), "-o", str(hid)], check=True)
    subprocess.run(["xcrun", "swiftc", "-import-objc-header", str(ROOT / "Modules/Sensors/bridge.h"), "-swift-version", "5", "-D", "THERM_READ_ONLY",
                    str(ROOT / "SMC/smc.swift"), str(ROOT / "SMC/ThermalSensors.swift"),
                    str(ROOT / "Tools/SensorProbe/main.swift"), str(hid), "-framework", "IOKit", "-o", str(binary)], check=True)
    symbols = subprocess.check_output(["nm", "-j", str(binary)], text=True)
    assert not any(name in symbols for name in ["setFanMode", "setFanSpeed", "resetFanControl"])
    result = subprocess.run([str(binary), args.context, str(args.samples)], capture_output=True, text=True)
    import sys
    for line in result.stdout.splitlines():
        print(line, file=sys.stdout if line.startswith("{") else sys.stderr)
    if result.stderr:
        print(result.stderr, file=sys.stderr, end="")
    result.check_returncode()
