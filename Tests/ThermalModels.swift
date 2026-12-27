import Foundation
import Kit

func expect(_ condition: Bool, _ message: String) {
    guard condition else { print("FAIL: \(message)"); exit(1) }
    print("PASS: \(message)")
}
var sensor = Sensor(key: "Te05", name: "CPU thermal zone", value: 40, group: .CPU, type: .temperature, platforms: [])
sensor.availability = .denied
expect(sensor.formattedValue == "—" && sensor.formattedPopupValue == "—" && sensor.formattedMiniValue == "—", "unavailable sensor formats never expose the last numeric value")
let encoded = try JSONEncoder().encode(sensor)
let restored = try JSONDecoder().decode(Sensor.self, from: encoded)
expect(restored.availability == .denied, "sensor failure status survives serialization")
var fan = Fan(id: 0, key: "F0Ac", name: "Fan 1", minSpeed: 2000, maxSpeed: 7000, value: 0, mode: .automatic)
expect(fan.formattedValue == "0 RPM", "stopped fan remains a valid zero-RPM measurement")
fan.value = 2500
fan.availability = .failed
expect(fan.formattedValue == "—" && fan.formattedPopupValue == "—", "failed fan does not show an old speed")

let popup = TemperatureHarness()
popup.temperatureCache.value = (42, ProcessInfo.processInfo.systemUptime - 6, 5)
popup.temperatureCache.replay(render: popup.renderTemperature)
expect(popup.temperatureCircle?.text == "—" && popup.temperatureCache.value == nil, "reopening the CPU popup discards an expired temperature")
popup.renderTemperature((42, ProcessInfo.processInfo.systemUptime, 5))
expect(popup.temperatureCircle?.value == 0.42, "fresh CPU temperature still renders")
popup.renderTemperature((nil, ProcessInfo.processInfo.systemUptime, 5))
expect(popup.temperatureCircle?.text == "—", "failed CPU temperature clears its display")
popup.renderTemperature((42, ProcessInfo.processInfo.systemUptime - 6, 15))
expect(popup.temperatureCircle?.value == 0.42, "saver sampling retains a current temperature using its acquisition age")
popup.renderTemperature((42, ProcessInfo.processInfo.systemUptime - 16, 15))
expect(popup.temperatureCircle?.text == "—", "saver temperature expires without being restamped on replay")

sensor.average = true
let aggregates = CalculatedSensorsHarness().initCalculatedSensors([sensor])
let hottest = aggregates.first { $0.key == "Hottest CPU" }
expect(hottest?.availability == .failed && hottest?.formattedValue == "—", "initially unavailable CPU zones retain a recoverable hottest-CPU aggregate")
let ineligible = Sensor(key: "Tp01", name: "Unvalidated zone", value: 40, group: .CPU, type: .temperature, platforms: [])
expect(CalculatedSensorsHarness().initCalculatedSensors([ineligible]).isEmpty, "ineligible CPU zones do not create a default aggregate")

let fans = Sensors_List()
fans.update { _ in [fan] }
expect(!fanIconSpins(fans), "a failed fan's previous RPM does not spin the icon")
fan.availability = .available
fans.update { _ in [fan] }
expect(fanIconSpins(fans), "an available running fan spins the icon")
let rpmOnly = Sensor(key: "F0Ac", name: "Fan 1", value: 2500, group: .sensor, type: .fan, platforms: [])
fans.update { _ in [rpmOnly] }
expect(fanIconSpins(fans), "an RPM-only native fan spins the icon without an invented maximum speed")
