//
//  readers.swift
//  Net
//
//  Created by Serhiy Mytrovtsiy on 24/05/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Foundation
import Kit
import SystemConfiguration
import Darwin

internal class UsageReader: Reader<Network_Usage> {
    private let stateLock = NSLock()
    private var previous: (interface: String, bytes: Bandwidth, time: TimeInterval)?
    private var total = Bandwidth()

    private func resetBaseline() {
        self.stateLock.lock()
        self.previous = nil
        self.stateLock.unlock()
    }

    public override func pause() {
        super.pause()
        self.resetBaseline()
    }

    public override func stop() {
        super.stop()
        self.resetBaseline()
    }

    public override func read() {
        self.stateLock.lock()
        defer { self.stateLock.unlock() }
        let automatic = ["IPv4", "IPv6"].compactMap { family -> String? in
            let state = SCDynamicStoreCopyValue(nil, "State:/Network/Global/\(family)" as CFString) as? [String: Any]
            return state?["PrimaryInterface"] as? String
        }.first ?? ""
        let selected = Store.shared.string(key: "Network_interface", defaultValue: "")
        let interfaceID = selected.isEmpty ? automatic : selected
        let now = ProcessInfo.processInfo.systemUptime
        var value = Network_Usage()
        guard !interfaceID.isEmpty, let bytes = self.getBytesInfo(interfaceID) else {
            self.previous = nil
            self.callback(value)
            return
        }
        value.interface = Network_interface(status: true, displayName: interfaceID, BSDName: interfaceID)
        value.status = true // Local interface counters exist; this does not imply internet connectivity.
        if let previous = self.previous, previous.interface == interfaceID, now > previous.time {
            let elapsed = now - previous.time
            let upload = max(0, bytes.upload - previous.bytes.upload)
            let download = max(0, bytes.download - previous.bytes.download)
            value.bandwidth = Bandwidth(upload: Int64(Double(upload) / elapsed), download: Int64(Double(download) / elapsed))
            self.total.upload += upload
            self.total.download += download
        }
        self.previous = (interfaceID, bytes, now)
        value.total = self.total
        self.callback(value)
    }

    private func getBytesInfo(_ interfaceID: String) -> Bandwidth? {
        let index = if_nametoindex(interfaceID)
        guard index != 0 else { return nil }
        
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, Int32(index)]
        var size: size_t = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, u_int(mib.count), &buffer, &size, nil, 0) == 0 else { return nil }
        
        var offset = 0
        while offset + MemoryLayout<if_msghdr>.size <= size {
            var header = if_msghdr()
            buffer.withUnsafeBytes { src in
                _ = memcpy(&header, src.baseAddress?.advanced(by: offset), MemoryLayout<if_msghdr>.size)
            }
            guard header.ifm_msglen > 0 else { return nil }
            
            if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= size {
                var header2 = if_msghdr2()
                buffer.withUnsafeBytes { src in
                    _ = memcpy(&header2, src.baseAddress?.advanced(by: offset), MemoryLayout<if_msghdr2>.size)
                }
                if UInt32(header2.ifm_index) == index {
                    return Bandwidth(
                        upload: Int64(clamping: header2.ifm_data.ifi_obytes),
                        download: Int64(clamping: header2.ifm_data.ifi_ibytes)
                    )
                }
            }
            
            offset += Int(header.ifm_msglen)
        }
        
        return nil
    }
}
