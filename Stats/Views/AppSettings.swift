//
//  AppSettings.swift
//  Stats
//
//  Created by Serhiy Mytrovtsiy on 15/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit

class ApplicationSettings: NSStackView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        self.orientation = .vertical
        self.spacing = Constants.Settings.margin
        self.addArrangedSubview(PreferencesSection([
            PreferencesRow("Temperature", component: selectView(action: #selector(temperature), items: TemperatureUnits,
                selected: Store.shared.string(key: "temperature_units", defaultValue: "system"))),
            PreferencesRow("Battery-saver sampling", component: switchView(action: #selector(sampling),
                state: Store.shared.string(key: "Therm_samplingProfile", defaultValue: "normal") == "batterySaver")),
            PreferencesRow("Show Dock icon", component: switchView(action: #selector(dock),
                state: Store.shared.bool(key: "dockIcon", defaultValue: false))),
            PreferencesRow("Combine menu bar items", component: switchView(action: #selector(combine),
                state: Store.shared.bool(key: "CombinedModules", defaultValue: false)))
        ]))
        self.addArrangedSubview(NSTextField(wrappingLabelWithString:
            "Therm runs locally and reads system metrics. Automatic updates, remote monitoring, fan controls, notifications, and launch at login are disabled in this development phase."))
        self.addArrangedSubview(NSTextField(wrappingLabelWithString:
            "Based on Stats by Serhiy Mytrovtsiy, under the MIT license. Third-party license notices are included in Therm.app/Contents/Resources/Licenses."))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func sampling(_ sender: NSButton) {
        Store.shared.set(key: "Therm_samplingProfile", value: sender.state == .on ? "batterySaver" : "normal")
        NotificationCenter.default.post(name: Notification.Name("ThermSamplingPreferencesChanged"), object: nil)
    }
    @objc private func temperature(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        Store.shared.set(key: "temperature_units", value: key)
    }
    @objc private func dock(_ sender: NSButton) {
        let enabled = sender.state == .on
        Store.shared.set(key: "dockIcon", value: enabled)
        NSApp.setActivationPolicy(enabled ? .regular : .accessory)
    }
    @objc private func combine(_ sender: NSButton) {
        Store.shared.set(key: "CombinedModules", value: sender.state == .on)
        NotificationCenter.default.post(name: .toggleOneView, object: nil)
    }
}
