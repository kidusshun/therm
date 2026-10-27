#!/usr/bin/env python3
"""Exercise production presentation methods with inert views; no AppKit or hardware launch."""
from pathlib import Path
import os
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
products = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT / "build/phase6/Build/Products/Debug"


def method(path, signature):
    source = (ROOT / path).read_text()
    start = source.index(signature)
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end].replace("public func", "func", 1).replace("fileprivate func", "func", 1)


module_methods = "\n".join(method("Kit/module/module.swift", "public func " + name + "(") for name in
                           ["updateSnapshot", "changed", "refreshMonitoringPresentation", "setMonitoringAvailable"])
appear = method("Stats/Views/CombinedView.swift", "fileprivate func appear(")
source = """import Foundation
import CoreGraphics
import ThermMonitoring

class NSView: NSObject {
    enum Ordering { case above }
    var frame: NSRect
    var bounds: NSRect { frame }
    var subviews: [NSView] = []
    weak var superview: NSView?
    init(frame: NSRect = .zero) { self.frame = frame }
    func addSubview(_ view: NSView, positioned: Ordering, relativeTo: NSView?) {
        view.removeFromSuperview(); subviews.append(view); view.superview = self
    }
    func removeFromSuperview() {
        superview?.subviews.removeAll { $0 === self }; superview = nil
    }
}
final class MonitoringUnavailableView: NSView {
    let compact: Bool
    init(frame: NSRect, compact: Bool) { self.compact = compact; super.init(frame: frame) }
}
struct Widget { let item = NSView() }
struct MenuBar { let view = NSView(); let widgets = [Widget(), Widget()] }
final class Module {
    let menuBar = MenuBar()
    let popupView: NSView? = NSView(), portal: NSView? = NSView(), previewView: NSView? = NSView()
    var monitoringMasks: [NSView: NSView] = [:]
    var latestSnapshot: MetricSnapshot?
    var presentedUpdates: [MetricID: MetricUpdate] = [:]
    var enabled = true, portalVisible = false
    var renderedCPU: Double? = 99
    var renderedUptime: TimeInterval?
    var consumeCount = 0
    func consume(_ snapshot: MetricSnapshot) {
        consumeCount += 1
        guard changed(snapshot[.cpu]), portalVisible else { return }
        renderedCPU = snapshot.cpu.value?.overallPercent
        renderedUptime = snapshot.cpu.sampledAt.uptime
    }
""" + module_methods + "\n}\nvar modules: [Module] = []\nfinal class CombinedPopup {\n" + appear + "\n}\n" + """
func expect(_ condition: Bool, _ message: String) {
    guard condition else { print("FAIL: \\(message)"); exit(1) }
    print("PASS: \\(message)")
}
let module = Module(), statusButton = NSView()
statusButton.addSubview(module.menuBar.widgets[0].item, positioned: .above, relativeTo: nil)
module.setMonitoringAvailable(false)
expect(module.menuBar.view.superview == nil && module.menuBar.widgets.allSatisfy {
    $0.item.subviews.contains { $0 is MonitoringUnavailableView }
}, "failure masks separate status-item widgets, including inactive alternatives")
expect(module.menuBar.widgets.allSatisfy { ($0.item.subviews.first as? MonitoringUnavailableView)?.compact == true },
       "menu widgets use the compact unavailable label")
module.setMonitoringAvailable(true)
expect(module.monitoringMasks.isEmpty && module.menuBar.widgets.allSatisfy { $0.item.subviews.isEmpty },
       "recovery removes all widget masks")

let time = SampleTime(date: Date(), uptime: ProcessInfo.processInfo.systemUptime)
let fresh = MockSnapshots.make(.idle, at: time)
module.updateSnapshot(fresh)
let disabled = Module(); disabled.enabled = false
modules = [module, disabled]
expect(module.renderedCPU == 99, "a hidden portal retains its previous rendering before reopen")
module.portalVisible = true
CombinedPopup().appear()
expect(module.renderedCPU == fresh.cpu.value?.overallPercent && module.renderedUptime == time.uptime && disabled.consumeCount == 0,
       "combined opening replays the current acquisition without refreshing disabled modules")
module.portalVisible = false
let oldTime = SampleTime(date: time.date.addingTimeInterval(-100), uptime: time.uptime - 100)
module.updateSnapshot(MockSnapshots.make(.idle, at: oldTime))
module.portalVisible = true
CombinedPopup().appear()
expect(module.renderedCPU == nil && module.renderedUptime == oldTime.uptime,
       "combined reopening clears expired values without restamping their acquisition")
"""
with tempfile.TemporaryDirectory(prefix="therm-monitoring-presentation-") as directory:
    main = Path(directory) / "main.swift"
    main.write_text(source)
    binary = Path(directory) / "tests"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-F", str(products), "-I", str(products),
                    "-framework", "Kit", str(main), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], env=dict(os.environ, DYLD_FRAMEWORK_PATH=str(products)), check=True)
