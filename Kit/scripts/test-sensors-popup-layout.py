#!/usr/bin/env python3
"""Check the real Sensors popup layout without windows, sampling, or hardware access."""
from pathlib import Path
import os
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
products = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT / "build/phase6/Build/Products/Debug"

source = """import Cocoa
import Kit
@testable import Sensors

func expectWidth(_ popup: Popup, _ message: String) {
    guard abs(popup.frame.width - Constants.Popup.width) < 0.001 else {
        print("FAIL: \\(message); width \\(popup.frame.width), expected \\(Constants.Popup.width)")
        exit(1)
    }
    print("PASS: \\(message)")
}

let popup = Popup()
let scroll = NSScrollView(frame: NSRect(
    x: 0, y: 0, width: Constants.Popup.width + Constants.Popup.margins * 2, height: 700
))
scroll.documentView = popup
func layout() {
    scroll.layoutSubtreeIfNeeded()
    popup.layoutSubtreeIfNeeded()
}

layout()
expectWidth(popup, "empty Sensors popup retains its readable width before sampling")
let sensor = Sensor(key: "therm-layout-test", name: "Test CPU", value: 42,
                    group: .CPU, type: .temperature, platforms: [])
popup.setup([sensor])
layout()
expectWidth(popup, "late-arriving sensors retain the readable popup width")
guard !popup.arrangedSubviews.isEmpty,
      popup.arrangedSubviews.allSatisfy({ abs($0.frame.width - Constants.Popup.width) < 0.001 }) else {
    print("FAIL: sensor rows must span the readable popup width")
    exit(1)
}
popup.setup([])
layout()
popup.setup([sensor])
layout()
expectWidth(popup, "clearing and rebuilding sensors preserves popup width")
"""

with tempfile.TemporaryDirectory(prefix="therm-sensors-layout-") as directory:
    main = Path(directory) / "main.swift"
    main.write_text(source)
    binary = Path(directory) / "tests"
    subprocess.run(["xcrun", "swiftc", "-Xcc", f"-I{ROOT / 'Kit/lldb'}", "-swift-version", "5", "-F", str(products), "-I", str(products),
                    "-framework", "Kit", "-framework", "Sensors", str(main), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], env=dict(os.environ, DYLD_FRAMEWORK_PATH=str(products)), check=True)
