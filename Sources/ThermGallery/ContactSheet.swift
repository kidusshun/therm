import AppKit
import SwiftUI
@testable import ThermUI

/// Every style side by side, named, for choosing between them.
struct ContactSheet: View {
    let folder: URL
    let dark: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 34) {
            ForEach([0, 5], id: \.self) { start in
                HStack(alignment: .top, spacing: 26) {
                    ForEach(Array(InterfaceStyle.allCases[start..<start + 5].enumerated()), id: \.element) { offset, style in
                        VStack(alignment: .leading, spacing: 10) {
                            Text("\(start + offset + 1)  \(style.title)").font(.system(size: 22, weight: .semibold)).foregroundStyle(dark ? .white : .black)
                            if let image = NSImage(contentsOf: folder.appending(path: "\(style.rawValue)-busy-\(dark ? "dark" : "light").png")) {
                                Image(nsImage: image).clipShape(.rect(cornerRadius: 12))
                                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.gray.opacity(0.35)) }
                            }
                        }
                    }
                }
            }
        }
        .padding(32)
        .background(dark ? Color(hex: 0x3A3F44) : Color(hex: 0xD5DADF))
        .fixedSize()
    }
}
