//
//  popup.swift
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

internal class Popup: PopupWrapper {
    private let download = ValueField()
    private let upload = ValueField()
    private let interface = LabelField("Waiting for local counters")
    public init() {
        super.init(.network, frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: 100))
        self.orientation = .vertical
        self.spacing = 8
        self.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        self.addArrangedSubview(self.interface)
        for (title, field) in [("Download", self.download), ("Upload", self.upload)] {
            let row = NSStackView(views: [LabelField(title), field])
            row.distribution = .fillEqually
            self.addArrangedSubview(row)
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    public func usageCallback(_ value: Network_Usage) {
        DispatchQueue.main.async {
            self.interface.stringValue = value.interface?.BSDName ?? "No local interface"
            self.download.stringValue = Units(bytes: value.bandwidth.download).getReadableSpeed()
            self.upload.stringValue = Units(bytes: value.bandwidth.upload).getReadableSpeed()
        }
    }
}
