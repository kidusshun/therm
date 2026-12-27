import AppKit
import SwiftUI
import ThermMonitoring

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, style, incidents, history, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: "General"
        case .style: "Style"
        case .incidents: "Incidents"
        case .history: "History"
        case .about: "About"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .style: "paintpalette"
        case .incidents: "bell"
        case .history: "clock.arrow.circlepath"
        case .about: "info.circle"
        }
    }
}

/// Which page is showing, so other windows can open settings at the right place.
@MainActor @Observable final class SettingsRoute { var pane: SettingsPane = .general }

struct SettingsView: View {
    @Bindable var app: AppModel
    @Bindable var route: SettingsRoute

    var body: some View {
        SidebarShell(items: SettingsPane.allCases, selection: $route.pane, tokens: app.style.tokens) { pane in
            Label(pane.title, systemImage: pane.symbol)
        } page: {
            VStack(alignment: .leading, spacing: 0) {
                Text(route.pane.title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    .frame(height: 52).padding(.horizontal, 26)
                ScrollView {
                    Group {
                        switch route.pane {
                        case .general: GeneralPane(app: app)
                        case .style: StylePane(app: app)
                        case .incidents: IncidentsPane(app: app)
                        case .history: HistoryPane(app: app)
                        case .about: AboutPane(tokens: app.style.tokens)
                        }
                    }
                    .padding(.horizontal, 26).padding(.top, 8).padding(.bottom, 28)
                    .frame(maxWidth: 760, alignment: .leading)
                }
            }
        }
        .frame(minWidth: 740, minHeight: 500)
    }
}

/// A setting: its name and what it does on the left, the control on the right.
struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let control: Control
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 20) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .accessibilityHidden(true)
            Spacer(minLength: 0)
            control.labelsHidden().accessibilityLabel(title).accessibilityHint(detail ?? "")
        }
    }
}

// MARK: General

struct GeneralPane: View {
    @Bindable var app: AppModel
    private var tokens: StyleTokens { app.style.tokens }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageSection(title: "Menu bar") {
                RowStack(tokens: tokens) {
                    ForEach(MenuBarMetric.allCases, id: \.self) { metric in
                        SettingRow(title: Self.title(metric)) { Toggle("", isOn: shown(metric)).toggleStyle(.switch).controlSize(.small) }
                    }
                    SettingRow(title: "Names above the readings") { Toggle("", isOn: $app.preferences.menuBarLabels).toggleStyle(.switch).controlSize(.small) }
                }
                Text(app.preferences.menuBarMetrics.isEmpty ? "The menu bar shows a thermometer icon." : "Shows now: \(app.menuBar().text)")
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
            if app.style == .quiet {
                PageSection(title: "Panel") {
                    RowStack(tokens: tokens) {
                        ForEach(SummaryCard.allCases, id: \.self) { card in
                            SettingRow(title: Self.title(card)) {
                                // One card always stays.
                                Toggle("", isOn: shown(card)).toggleStyle(.switch).controlSize(.small)
                                    .disabled(app.preferences.hiddenCards.count >= SummaryCard.allCases.count - 1 && !app.preferences.hiddenCards.contains(card))
                            }
                        }
                    }
                }
            }
            PageSection(title: "Readings") {
                RowStack(tokens: tokens) {
                    SettingRow(title: "Temperature") {
                        Picker("", selection: $app.preferences.temperatureUnit) {
                            Text("Follow macOS").tag(TemperatureUnit.system)
                            Text("Celsius").tag(TemperatureUnit.celsius)
                            Text("Fahrenheit").tag(TemperatureUnit.fahrenheit)
                        }
                        .fixedSize()
                    }
                    SettingRow(title: "Battery saver", detail: "Reads every 5 seconds instead of every 1 or 2.") {
                        Toggle("", isOn: Binding(get: { app.preferences.samplingProfile == .batterySaver },
                                                 set: { app.preferences.samplingProfile = $0 ? .batterySaver : .normal }))
                            .toggleStyle(.switch).controlSize(.small)
                    }
                }
            }
            PageSection(title: "Startup") { LoginRow(access: app.access) }
        }
    }

    static func title(_ metric: MenuBarMetric) -> String {
        switch metric {
        case .cpuTemperature: "CPU temperature"
        case .cpuUsage: "CPU load"
        case .memory: "Memory used"
        case .network: "Download speed"
        case .battery: "Battery charge"
        }
    }

    static func title(_ card: SummaryCard) -> String {
        switch card {
        case .temperatures: "Temperatures and fans"
        case .cpu: "CPU"
        case .apps: "Busiest apps"
        case .battery: "Battery"
        case .memory: "Memory"
        case .network: "Network"
        case .disk: "Startup disk"
        }
    }

    private func shown(_ card: SummaryCard) -> Binding<Bool> {
        Binding(get: { !app.preferences.hiddenCards.contains(card) },
                set: { on in if on { app.preferences.hiddenCards.remove(card) } else { app.preferences.hiddenCards.insert(card) } })
    }

    /// Keeps one fixed order, so turning a reading off and on again never shuffles the menu bar.
    private func shown(_ metric: MenuBarMetric) -> Binding<Bool> {
        Binding(get: { app.preferences.menuBarMetrics.contains(metric) }, set: { on in
            let kept = app.preferences.menuBarMetrics
            app.preferences.menuBarMetrics = MenuBarMetric.allCases.filter { $0 == metric ? on : kept.contains($0) }
        })
    }
}

/// macOS owns this setting, so it is read back each time rather than stored.
struct LoginRow: View {
    let access: SystemAccess
    @State private var status = SystemAccess.LoginStatus.off
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingRow(title: "Open Therm when you log in", detail: note) {
                Toggle("", isOn: Binding(get: { status == .on || status == .needsApproval }, set: change))
                    .toggleStyle(.switch).controlSize(.small).disabled(status == .unavailable)
            }
            if status == .needsApproval { Button("Open Login Items settings") { SystemAccess.openLoginSettings() } }
        }
        .onAppear { status = access.loginStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in status = access.loginStatus() }
    }

    private var note: String? {
        if let failure { return "macOS refused the change: \(failure)" }
        return switch status {
        case .needsApproval: "macOS is waiting for you to allow Therm in Login Items."
        case .unavailable: "Only available in the installed app."
        case .on, .off: nil
        }
    }

    private func change(_ on: Bool) {
        do { try access.setLogin(on); failure = nil } catch { failure = error.localizedDescription }
        status = access.loginStatus()
    }
}

/// Turning this on is the only thing that ever asks macOS for notification permission.
struct NotificationRow: View {
    @Bindable var app: AppModel
    @State private var refused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingRow(title: "Notify me about incidents",
                       detail: refused ? "macOS isn’t allowing notifications from Therm. Incidents are still recorded here."
                           : "For example, CPU load that stays high. At most one every 10 minutes for each condition.") {
                Toggle("", isOn: Binding(get: { app.preferences.notificationsEnabled }, set: change)).toggleStyle(.switch).controlSize(.small)
            }
            if refused { Button("Open Notifications settings") { SystemAccess.openNotificationSettings() } }
        }
    }

    private func change(_ on: Bool) {
        guard on else { app.preferences.notificationsEnabled = false; refused = false; return }
        Task {
            let allowed = await app.access.requestNotifications()
            app.preferences.notificationsEnabled = allowed
            refused = !allowed
        }
    }
}

// MARK: Style

struct StylePane: View {
    @Bindable var app: AppModel
    /// Taken once, so ten previews do not redraw every second.
    @State private var frozen: SummaryModel?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("The style applies to the menu-bar panel, details and settings. These previews use your Mac’s readings.").foregroundStyle(.secondary)
            LazyVGrid(columns: [.init(.adaptive(minimum: 210), spacing: 18, alignment: .top)], alignment: .leading, spacing: 22) {
                ForEach(InterfaceStyle.allCases) { style in
                    if let model = frozen ?? app.summary { StyleCard(style: style, model: model, chosen: app.style == style) { app.style = style } }
                }
            }
        }
        .onAppear { frozen = app.summary }
    }
}

private struct StyleCard: View {
    let style: InterfaceStyle
    let model: SummaryModel
    let chosen: Bool
    let choose: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var preview: NSImage?

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .top) {
                    style.tokens.background ?? Color(nsColor: .windowBackgroundColor)
                    if let preview { Image(nsImage: preview).resizable().scaledToFit().padding(style == .field ? 0 : 6) }
                }
                .frame(height: 230, alignment: .top)
                .clipShape(.rect(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(chosen ? Color.accentColor : .primary.opacity(0.14), lineWidth: chosen ? 3 : 1) }
                HStack(spacing: 5) {
                    Text(style.title).fontWeight(.medium)
                    if chosen { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                }
                Text(style.summary).font(.callout).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
            }
            .fontDesign(.default)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(style.title). \(style.summary)")
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .task(id: scheme) { preview = Self.draw(style, model, scheme) }
    }

    /// A still picture: a live copy would bring its own buttons and keyboard shortcuts.
    static func draw(_ style: InterfaceStyle, _ model: SummaryModel, _ scheme: ColorScheme) -> NSImage? {
        let renderer = ImageRenderer(content: SummaryView(style: style, model: model).environment(\.colorScheme, scheme))
        renderer.scale = 2
        var image: NSImage?
        NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { image = renderer.nsImage }
        return image
    }
}

// MARK: Incidents

struct IncidentsPane: View {
    @Bindable var app: AppModel
    private var tokens: StyleTokens { app.style.tokens }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageSection(title: "Notifications") { NotificationRow(app: app) }
            PageSection(title: "Record an incident for") {
                RowStack(tokens: tokens) { ForEach($app.preferences.alertRules) { RuleRow(rule: $0, unit: app.preferences.temperatureUnit) } }
                Text("Time only counts while fresh readings confirm the condition. Sleep and missing readings don’t.").font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

struct RuleRow: View {
    @Binding var rule: AlertRule
    let unit: TemperatureUnit

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingRow(title: rule.id.title, detail: detail) { Toggle("", isOn: $rule.enabled).toggleStyle(.switch).controlSize(.small) }
            if rule.enabled {
                HStack(spacing: 22) {
                    threshold
                    if rule.sustainedSeconds > 0 {
                        Stepper("For \(Int(rule.sustainedSeconds)) seconds", value: $rule.sustainedSeconds, in: 10...600, step: 10).monospacedDigit()
                    }
                }
                .font(.callout)
            }
        }
    }

    private var detail: String? {
        switch rule.id {
        case .thermalPressure: "When macOS reports a serious or critical thermal state."
        case .memoryPressure: "When macOS reports critical memory pressure."
        case .lowBattery: "Only while running on battery."
        case .temperature: "There is no single safe limit for every Mac, so this one starts off and you choose the number."
        case .highCPU, .lowDisk: nil
        }
    }

    private var limit: Binding<Double> { Binding(get: { rule.threshold ?? 0 }, set: { rule.threshold = $0 }) }

    @ViewBuilder private var threshold: some View {
        switch rule.id {
        case .highCPU: Stepper("Above \(Format.percent(rule.threshold))", value: limit, in: 30...95, step: 5).monospacedDigit()
        case .lowBattery: Stepper("Below \(Format.percent(rule.threshold))", value: limit, in: 5...50, step: 5).monospacedDigit()
        case .lowDisk: Stepper("Below \(Format.bytes(rule.threshold))", value: limit, in: 1_073_741_824...214_748_364_800, step: 1_073_741_824).monospacedDigit()
        case .temperature:
            HStack(spacing: 6) {
                Text("Above")
                TextField("Choose", value: degrees, format: .number.precision(.fractionLength(0))).textFieldStyle(.roundedBorder).frame(width: 74)
                    .accessibilityLabel("Temperature limit")
                Text(unit.usesFahrenheit ? "°F" : "°C")
                if rule.threshold == nil { Text("Enter a temperature to start").foregroundStyle(.secondary) }
            }
        case .thermalPressure, .memoryPressure: EmptyView()
        }
    }

    /// Typed in the unit on screen, stored in Celsius.
    private var degrees: Binding<Double?> {
        Binding(get: { rule.threshold.map { Format.display($0, unit: unit) } },
                set: { shown in rule.threshold = shown.map { min(130, max(20, unit.usesFahrenheit ? ($0 - 32) * 5 / 9 : $0)) } })
    }
}

// MARK: History and about

struct HistoryPane: View {
    let app: AppModel
    @State private var size: Int?
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let problem = app.historyProblem { HistoryProblem(problem: problem, app: app, tokens: app.style.tokens) }
            PageSection(title: "Stored on this Mac") {
                RowStack(tokens: app.style.tokens) {
                    FactRow(title: "Space used", value: Format.bytes(size.map(Double.init)))
                    FactRow(title: "Readings, incidents and busy apps", value: "24 hours")
                    FactRow(title: "Battery charge and power source", value: "30 days")
                    FactRow(title: "Size limit", value: "50 MB")
                }
            }
            Text("Therm stores readings, incidents, and the names and CPU shares of the five busiest apps."
                + " It never stores window titles, file paths, or where your network traffic goes, and nothing leaves your Mac.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Clear history…") { confirming = true }
        }
        .task(id: app.historyRevision) {
            await app.history.writeFinished()
            size = await app.history.store.fileSize
        }
        .confirmationDialog("Clear all stored history?", isPresented: $confirming) {
            Button("Clear history", role: .destructive) { Task { await app.clearHistory() } }
        } message: { Text("This removes every stored reading and past incident. Your settings are kept.") }
    }
}

struct AboutPane: View {
    let tokens: StyleTokens
    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "development build" }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Therm").font(.largeTitle.weight(.semibold))
                Text("Version \(version)").foregroundStyle(.secondary)
            }
            Text("Therm only reads. It doesn’t control fans, quit apps, use the network, or need an account.").fixedSize(horizontal: false, vertical: true)
            PageSection(title: "Based on Stats") {
                Text("Therm is an independent fork of Stats by Serhiy Mytrovtsiy, used under the MIT license.").foregroundStyle(.secondary)
                ScrollView {
                    Text(Self.license).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                .frame(height: 190).background(tokens.panel, in: .rect(cornerRadius: tokens.corner))
            }
        }
    }

    private static let license: String = {
        guard let url = Bundle.main.url(forResource: "Stats-MIT", withExtension: "txt", subdirectory: "Licenses"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "The full license is in the LICENSE file of the Therm source code." }
        return text
    }()
}
