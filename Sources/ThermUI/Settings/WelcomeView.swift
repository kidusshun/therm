import SwiftUI
import ThermMonitoring

/// Shown once. Both switches start off, and Therm works fully without either.
struct WelcomeView: View {
    let app: AppModel
    let done: () -> Void
    private var tokens: StyleTokens { app.style.tokens }

    private var sensorNote: String {
        let status = app.snapshot.sensors.availability
        return status == .unsupported
            ? "Therm can’t read this Mac’s temperature sensors yet, so temperatures show a dash. Everything else works."
            : "Temperatures come from zones on the chip, not from single cores. If a sensor can’t be read, Therm shows a dash instead of guessing."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Therm is in your menu bar").font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text("Click it to see how warm your Mac is and what may be adding to it.").foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 14) {
                point("thermometer.medium", sensorNote)
                point("lock", "Everything stays on this Mac. Therm only reads: it needs no account, no helper and no password.")
                point("clock.arrow.circlepath", "It keeps 24 hours of history, so you can look back at a spike.")
            }
            PageSection(title: "Optional") {
                RowStack(tokens: tokens) {
                    NotificationRow(app: app)
                    LoginRow(access: app.access)
                }
            }
            HStack {
                Text("You can change these later in Settings.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Show Therm", action: done).keyboardShortcut(.defaultAction).controlSize(.large)
            }
        }
        .fontDesign(tokens.design)
        .padding(.horizontal, 30).padding(.top, 44).padding(.bottom, 26)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
        .background(tokens.background ?? Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea()
    }

    private func point(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(tokens.temperature).frame(width: 20).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
