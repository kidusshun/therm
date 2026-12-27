#!/usr/bin/env python3
"""Check production sensor model formatting/serialization without launching AppKit or accessing hardware."""
from pathlib import Path
import os
import subprocess
import tempfile
import sys
ROOT = Path(__file__).resolve().parents[2]
products = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT / "build/phase3/Build/Products/Debug"

def method(path, signature):
    """Compile the production method against inert collaborators; never initialize a hardware reader/view."""
    source = (ROOT / path).read_text()
    start = source.index(signature)
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end].replace("private func", "func", 1)

with tempfile.TemporaryDirectory(prefix="therm-thermal-models-") as directory:
    main = Path(directory) / "main.swift"
    main.write_bytes((ROOT / "Tests/ThermalModels.swift").read_bytes())
    fixtures = Path(directory) / "ProductionMethods.swift"
    icon = next(line.strip() for line in (ROOT / "Modules/Sensors/main.swift").read_text().splitlines()
                if "widget.setValue(value.sensors.contains" in line)
    fixtures.write_text("""import Foundation
import Kit
class NSView { var isHidden = false }
final class InertCircle: NSView {
    var text = ""; var toolTip: String?; var value = 0.0
    func setValue(_ value: Double) { self.value = value }
    func setText(_ value: String) { text = value }
    func display() {}
}
final class TemperatureHarness {
    let temperatureCache = PopupCache<(value: Double?, uptime: TimeInterval, maximumAge: TimeInterval)>()
    var temperatureCircle: InertCircle? = InertCircle()
""" + method("Modules/CPU/popup.swift", "private func renderTemperature(") + "\n}\n" +
        "final class CalculatedSensorsHarness { let HIDState = false\n" +
        method("Modules/Sensors/readers.swift", "private func initCalculatedSensors(") + "\n}\n" +
        "func fanIconSpins(_ value: Sensors_List) -> Bool { return " + icon[len("widget.setValue("):-1] + " }\n")
    binary = Path(directory) / "tests"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-F", str(products), "-I", str(products),
                    "-I", str(ROOT / "Kit/lldb"), "-I", str(ROOT / "Kit/lldb/include"),
                    "-framework", "Kit", str(ROOT / "Modules/Sensors/values.swift"), str(fixtures), str(main), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], env=dict(os.environ, DYLD_FRAMEWORK_PATH=str(products)), check=True)
