//
//  settings.swift
//  Net
//
//  Created by Serhiy Mytrovtsiy on 06/07/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit
import SystemConfiguration

internal class Settings: NSStackView, Settings_v {
    public init(_ module: ModuleType) {
        super.init(frame: .zero)
        self.orientation = .vertical
        self.spacing = Constants.Settings.margin
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    public func load(widgets: [widget_t]) {
        self.arrangedSubviews.forEach { $0.removeFromSuperview() }
        var interfaces = [KeyValue_t(key: "", value: "Automatic")]
        for item in SCNetworkInterfaceCopyAll() as NSArray {
            let interface = item as! SCNetworkInterface
            if let name = SCNetworkInterfaceGetBSDName(interface) as String? {
                interfaces.append(KeyValue_t(key: name, value: name))
            }
        }
        self.addArrangedSubview(PreferencesSection([
            PreferencesRow("Local interface", component: selectView(action: #selector(selectInterface), items: interfaces,
                selected: Store.shared.string(key: "Network_interface", defaultValue: "")))
        ]))
        self.addArrangedSubview(NSTextField(wrappingLabelWithString: "Reads local byte counters. No public IP lookup, connectivity probe, Wi-Fi location access, or destination tracking."))
    }
    @objc private func selectInterface(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        Store.shared.set(key: "Network_interface", value: key)
    }
}
