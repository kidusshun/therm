//
//  main.swift
//  Net
//
//  Created by Serhiy Mytrovtsiy on 24/05/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit
import ThermMonitoring
import SystemConfiguration

public enum Network_t: String, Codable {
    case wifi
    case ethernet
    case bluetooth
    case other
}

public struct Network_interface: Codable {
    var status: Bool = false
    var displayName: String = ""
    var BSDName: String = ""
    var address: String = ""
    var transmitRate: Double = 0
}

public struct Network_addr: Codable {
    var v4: String? = nil
    var v6: String? = nil
    var countryCode: String? = nil
}

public struct Network_wifi: Codable {
    var countryCode: String? = nil
    var ssid: String? = nil
    var bssid: String? = nil
    var RSSI: Int? = nil
    var noise: Int? = nil
    
    var standard: String? = nil
    var mode: String? = nil
    var security: String? = nil
    var channel: String? = nil
    
    var channelBand: String? = nil
    var channelWidth: String? = nil
    var channelNumber: String? = nil
    
    mutating func reset() {
        self.countryCode = nil
        self.ssid = nil
        self.bssid = nil
        self.RSSI = nil
        self.noise = nil
        self.standard = nil
        self.mode = nil
        self.security = nil
        self.channel = nil
        self.channelBand = nil
        self.channelWidth = nil
        self.channelNumber = nil
    }
}

public struct Bandwidth: Codable {
    var upload: Int64 = 0
    var download: Int64 = 0
}

enum WiFiLocationAuthorization: String, Codable {
    case notDetermined, denied, authorized
}

public struct Network_Usage: Codable {
    var bandwidth: Bandwidth = Bandwidth()
    var total: Bandwidth = Bandwidth()
    
    var laddr: Network_addr = Network_addr() // local ip
    var raddr: Network_addr = Network_addr() // remote ip
    
    var dns: [String] = []
    
    var interface: Network_interface? = nil
    var connectionType: Network_t? = nil
    var status: Bool = false
    
    var wifiDetails: Network_wifi = Network_wifi()
    var wifiLocationAuthorization: WiFiLocationAuthorization?
    
    mutating func reset() {
        self.bandwidth = Bandwidth()
        
        self.laddr = Network_addr()
        self.raddr = Network_addr()
        
        self.dns = []
        
        self.interface = nil
        self.connectionType = nil
        
        self.wifiDetails.reset()
    }
    

}

public struct Network_Connectivity: Codable {
    var status: Bool = false
    var latency: Double = 0
    var jitter: Double = 0
}

public struct Network_Process: Codable, Process_p {
    public var pid: Int
    public var name: String
    public var time: Date
    public var download: Int
    public var upload: Int
    public var icon: NSImage {
        get { ProcessIconCache.shared.icon(for: self.pid) }
    }
    
    public init(pid: Int = 0, name: String = "", time: Date = Date(), download: Int = 0, upload: Int = 0) {
        self.pid = pid
        self.name = name
        self.time = time
        self.download = download
        self.upload = upload
    }
}

// Network monitoring reads local interface byte counters only. It never probes a host.
public class Network: Module {
    private let popupView = Popup()
    private let settingsView = Settings(.network)
    private let portalView = Portal(.network, height: 90)

    public init() {
        super.init(moduleType: .network, popup: self.popupView, settings: self.settingsView, portal: self.portalView)
        guard self.available else { return }

    }
    private func usageCallback(_ value: Network_Usage) {
        self.popupView.usageCallback(value)
        self.portalView.usageCallback(value)
        self.menuBar.widgets.filter { $0.isActive }.forEach { widget in
            switch widget.item {
            case let speed as SpeedWidget:
                speed.setValue(input: value.bandwidth.download, output: value.bandwidth.upload)
            case let chart as NetworkChart:
                chart.setValue(upload: Double(value.bandwidth.upload), download: Double(value.bandwidth.download))
            default: break
            }
        }
    }

    public override func consume(_ snapshot: MetricSnapshot) {
        guard changed(snapshot[.network]) else { return }
        guard let rates = snapshot.network.currentValue(at: ProcessInfo.processInfo.systemUptime)?.combinedRates else {
            setMonitoringAvailable(false); return
        }
        setMonitoringAvailable(true)
        var usage = Network_Usage()
        usage.bandwidth.download = Int64(min(Double(Int64.max - 1024), rates.readBytesPerSecond))
        usage.bandwidth.upload = Int64(min(Double(Int64.max - 1024), rates.writeBytesPerSecond))
        usage.interface = Network_interface(status: true, displayName: "Combined", BSDName: "Active interfaces (excluding loopback)")
        usage.status = true
        self.usageCallback(usage)
    }


}
