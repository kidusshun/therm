//
//  main.swift
//  Sensors
//
//  Created by Serhiy Mytrovtsiy on 17/06/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit
import ThermMonitoring

public class Sensors: Module {
    private let popupView: Popup
    private let settingsView: Settings
    private let portalView: Portal
    
    private var fanValueState: FanValue {
        FanValue(rawValue: Store.shared.string(key: "\(self.config.name)_fanValue", defaultValue: "percentage")) ?? .percentage
    }
    
    private var selectedSensor: String
    
    public init() {
        self.settingsView = Settings(.sensors)
        self.popupView = Popup()
        self.portalView = Portal(.sensors)
        self.selectedSensor = Store.shared.string(key: "\(ModuleType.sensors.stringValue)_sensor", defaultValue: "Hottest CPU")
        
        super.init(
            moduleType: .sensors,
            popup: self.popupView,
            settings: self.settingsView,
            portal: self.portalView,
        )
        guard self.available else { return }
        
        self.settingsView.callback = { [weak self] in self?.refreshMonitoringPresentation() }
        self.settingsView.selectedHandler = { [weak self] value in
            self?.selectedSensor = value
            self?.refreshMonitoringPresentation()
        }
    }
    

    
    private func usageCallback(_ raw: Sensors_List?) {
        guard let value = raw, self.enabled else { return }
        
        self.popupView.usageCallback(value.sensors)
        self.portalView.usageCallback(value.sensors)
        
        let activeWidgets = self.menuBar.widgets.filter{ $0.isActive }
        
        activeWidgets.forEach { (w: SWidget) in
            switch w.item {
            case let widget as Mini:
                if let active = value.sensors.first(where: { $0.key == self.selectedSensor }), active.availability == .available {
                    var value: Double = active.localValue/100
                    var unit: String = active.type == .fan ? " RPM" : active.miniUnit
                    if let fan = active as? Fan, self.fanValueState == .percentage {
                        value = Double(fan.percentage)/100
                        unit = "%"
                    }
                    if value > 999 {
                        unit = ""
                    }
                    widget.setValue(value)
                    widget.setSuffix(unit)
                } else {
                    widget.setUnavailable()
                }
            case let widget as StackWidget:
                var list: [Stack_t] = []
                
                value.sensors.forEach { (s: Sensor_p) in
                    if s.state {
                        var value = s.formattedMiniValue
                        if let f = s as? Fan, f.availability == .available {
                            if self.fanValueState == .percentage {
                                value = "\(f.percentage)%"
                            }
                        }
                        list.append(Stack_t(key: s.key, value: value))
                    }
                }
                
                widget.setValues(list)
            case let widget as BarChart:
                var flatList: [[ColorValue]] = []
                value.sensors.filter{ $0 is Fan }.forEach { (s: Sensor_p) in
                    if s.state, let f = s as? Fan, f.availability == .available {
                        flatList.append([ColorValue(Double(f.percentage) / 100)])
                    }
                }
                widget.setValue(flatList)
            case let widget as IconWidget:
                widget.setValue(value.sensors.contains(where: { $0.type == .fan && !$0.isComputed && $0.availability == .available && $0.value > 0 }))
            default: break
            }
        }
    }
    private var sensorIDs: [String] = []
    public override func consume(_ snapshot: MetricSnapshot) {
        guard changed(snapshot[.sensors]) else { return }
        let time = ProcessInfo.processInfo.systemUptime
        guard let readings = snapshot.sensors.currentValue(at: time) else { setMonitoringAvailable(false); return }
        var values: [Sensor_p] = readings.map { reading in
            let available = SensorAvailability(rawValue: reading.measurement.status(at: time).rawValue) ?? .failed
            let group: SensorGroup = reading.location == .cpuZone ? .CPU : reading.location == .gpuZone ? .GPU : .sensor
            return Sensor(key: reading.id.replacingOccurrences(of: "AppleSMC:", with: ""), name: reading.label,
                          value: reading.measurement.currentValue(at: time) ?? 0, availability: available, group: group,
                          type: reading.unit == .rpm ? .fan : .temperature, platforms: Platform.all)
        }
        if readings.contains(where: { $0.location == .cpuZone && $0.useForDefaultCPU }) {
            let hottest = snapshot.hottestCPU(at: time)
            values.append(Sensor(key: "Hottest CPU", name: "Hottest CPU", value: hottest ?? 0,
                                 availability: hottest == nil ? .failed : .available, group: .CPU, type: .temperature,
                                 platforms: Platform.all, isComputed: true))
        }
        let ids = values.map(\.key)
        if ids != sensorIDs {
            sensorIDs = ids
            self.settingsView.setList(values)
            self.popupView.setup(values)
            self.portalView.setup(values)
        }
        let list = Sensors_List()
        list.update { _ in values }
        self.usageCallback(list)
        setMonitoringAvailable(true)
    }


}
