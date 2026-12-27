import AppKit
import SwiftUI
import ThermMonitoring

/// Ten complete looks for the same data. The choice carries into the details window and settings.
public enum InterfaceStyle: String, CaseIterable, Identifiable, Sendable {
    case quiet, dial, timeline, sentence, ledger, field, console, floorplan, thermometer, pocket
    public static let standard = InterfaceStyle.quiet
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .quiet: "Quiet"
        case .dial: "Dial"
        case .timeline: "Timeline"
        case .sentence: "Sentence"
        case .ledger: "Ledger"
        case .field: "Field"
        case .console: "Console"
        case .floorplan: "Floor plan"
        case .thermometer: "Thermometer"
        case .pocket: "Pocket"
        }
    }

    public var summary: String {
        switch self {
        case .quiet: "Cards with rings and bars for every part of the Mac"
        case .dial: "One instrument gauge with everything around it"
        case .timeline: "The last 15 minutes first, numbers second"
        case .sentence: "Says what is going on in plain words"
        case .ledger: "Every reading in one dense table"
        case .field: "The whole panel warms as the Mac does"
        case .console: "Monospaced text and block meters"
        case .floorplan: "Readings placed on a drawing of the Mac"
        case .thermometer: "All temperatures on one shared scale"
        case .pocket: "The smallest panel that still answers the question"
        }
    }
}

/// The parts of a style that other windows share.
struct StyleTokens {
    var temperature: Color
    var load: Color
    /// Partners for `load` in charts with more than one series. Checked for contrast and color blindness against the quiet cards.
    var second = Color.pair(0xD9467F, 0xE05A93)
    var third = Color.pair(0xBC8100, 0xD19A1A)
    var design: Font.Design = .default
    var corner: CGFloat = 10
    /// Nil when the style draws its own.
    var background: Color?
    var panel = Color.primary.opacity(0.055)
    var hairline = Color.primary.opacity(0.12)
}

extension InterfaceStyle {
    var tokens: StyleTokens {
        switch self {
        case .quiet: .init(temperature: .pair(0xE8590C, 0xE76624), load: .pair(0x257DE0, 0x338CED), corner: 12,
                           background: .pair(0xEBECEF, 0x1B1C21), panel: .pair(0xFAFAFB, 0x25262C), hairline: .pair(0xDBDCE0, 0x393B43))
        case .dial: .init(temperature: .pair(0xD9580F, 0xE76624), load: .pair(0x008F73, 0x00A888), corner: 14,
                          background: .pair(0xECECEA, 0x1B1C1B))
        case .timeline: .init(temperature: .pair(0xD9480F, 0xE76624), load: .pair(0x6A4CE2, 0x9887EF), corner: 8,
                              background: .pair(0xFFFFFF, 0x17161C))
        case .sentence: .init(temperature: .pair(0xB0431E, 0xDD6A45), load: .pair(0x2F6F9F, 0x4F94C4), design: .serif, corner: 4,
                              background: .pair(0xFBF8F2, 0x1D1A16))
        case .ledger: .init(temperature: .pair(0xC2410C, 0xE0702C), load: .pair(0x1D5FD1, 0x4A8DF0), corner: 0,
                            background: .pair(0xFFFFFF, 0x121417), panel: .primary.opacity(0.035))
        case .field: .init(temperature: .pair(0xB8431A, 0xE0703F), load: .pair(0x2F6F9F, 0x4F94C4), corner: 16)
        case .console: .init(temperature: .pair(0xA86400, 0xD28E05), load: .pair(0x008A5E, 0x00A888), design: .monospaced, corner: 2,
                             background: .pair(0xF4F1EA, 0x101010))
        case .floorplan: .init(temperature: .pair(0xD9580F, 0xE76624), load: .pair(0x257DE0, 0x338CED), corner: 6,
                               background: .pair(0xF3F6F9, 0x14181D))
        case .thermometer: .init(temperature: .pair(0xCF3A2C, 0xE85A48), load: .pair(0x2F76A8, 0x4A93C9), corner: 10,
                                 background: .pair(0xF7F8F8, 0x1A1C1E))
        case .pocket: .init(temperature: .pair(0xE0531F, 0xE76624), load: .pair(0x3F6BB0, 0x5B8FD6), corner: 7,
                            background: .pair(0xF6F6F7, 0x222224))
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }

    /// Follows the system appearance.
    static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(Color(hex: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light))
        })
    }

    /// How far along the display scale a temperature sits. A drawing scale, not a safety limit.
    static func heatFraction(_ celsius: Double?) -> Double {
        guard let celsius else { return 0 }
        return min(1, max(0, (celsius - 30) / 70))
    }
}

/// Picks the layout for a style.
public struct SummaryView: View {
    let style: InterfaceStyle
    let model: SummaryModel
    let actions: SummaryActions

    public init(style: InterfaceStyle, model: SummaryModel, actions: SummaryActions = .init()) {
        self.style = style; self.model = model; self.actions = actions
    }

    public var body: some View {
        Group {
            switch style {
            case .quiet: QuietSummary(model: model, actions: actions)
            case .dial: DialSummary(model: model, actions: actions)
            case .timeline: TimelineSummary(model: model, actions: actions)
            case .sentence: SentenceSummary(model: model, actions: actions)
            case .ledger: LedgerSummary(model: model, actions: actions)
            case .field: FieldSummary(model: model, actions: actions)
            case .console: ConsoleSummary(model: model, actions: actions)
            case .floorplan: FloorplanSummary(model: model, actions: actions)
            case .thermometer: ThermometerSummary(model: model, actions: actions)
            case .pocket: PocketSummary(model: model, actions: actions)
            }
        }
        .fontDesign(style.tokens.design)
        .fixedSize(horizontal: false, vertical: true)
        .background(style.tokens.background ?? .clear)
    }
}
