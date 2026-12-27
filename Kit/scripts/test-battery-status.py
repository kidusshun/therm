#!/usr/bin/env python3
"""Exercise the real battery status badge without windows or battery sampling."""
from pathlib import Path
import os
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
products = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT / "build/phase6/Build/Products/Debug"

source = """import Cocoa
import Kit
@testable import Battery

func labels(in view: NSView) -> [String] {
    let own = (view as? NSTextField).map { [$0.stringValue] } ?? []
    return own + view.subviews.flatMap { labels(in: $0) }
}
let badge = BatteryStatus()
func expect(_ value: Battery_Usage, _ key: String, _ message: String) {
    badge.set(value)
    let actual = labels(in: badge)
    guard actual == [localizedString(key)] else {
        print("FAIL: \\(message); labels \\(actual), expected \\(key)")
        exit(1)
    }
    print("PASS: \\(message)")
}
var value = Battery_Usage()
value.level = 0.79
value.isCharging = true
expect(value, "Charging", "active charging has the charging badge")
value.level = 0.8
value.isCharging = false
expect(value, "Plugged in", "AC attached without charging below full never claims Charging")
value.isCharging = true
expect(value, "Charging", "charging resumes after the non-charging state")
value.level = 1
value.isCharging = false
value.isCharged = true
expect(value, "Plugged in", "a full plugged-in battery retains its existing badge")
value.level = 0.8
value.isCharged = false
value.optimizedChargingEngaged = true
expect(value, "On hold", "known optimized-charging hold remains explicit")
value.optimizedChargingEngaged = false
value.isBatteryPowered = true
expect(value, "On battery", "battery power retains its existing badge")
"""

with tempfile.TemporaryDirectory(prefix="therm-battery-status-") as directory:
    main = Path(directory) / "main.swift"
    main.write_text(source)
    binary = Path(directory) / "tests"
    subprocess.run(["xcrun", "swiftc", "-Xcc", f"-I{ROOT / 'Kit/lldb'}", "-swift-version", "5", "-F", str(products), "-I", str(products),
                    "-framework", "Kit", "-framework", "Battery", str(main), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], env=dict(os.environ, DYLD_FRAMEWORK_PATH=str(products)), check=True)
