import AppKit
import SwiftUI

/// The frame shared by the details and settings windows: a plain list on the left, one page on the right, both in the chosen style.
struct SidebarShell<Item: Hashable & Identifiable, Row: View, Page: View>: View {
    let items: [Item]
    @Binding var selection: Item
    let tokens: StyleTokens
    @ViewBuilder let row: (Item) -> Row
    @ViewBuilder let page: Page

    var body: some View {
        HStack(spacing: 0) {
            List(items, selection: Binding(get: { selection }, set: { if let item = $0 { selection = item } })) { item in
                row(item).frame(height: 26).tag(item)
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .padding(.top, 38)
            .frame(width: 204)
            .background(tokens.panel)
            Rectangle().fill(tokens.hairline).frame(width: 1)
            page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .fontDesign(tokens.design)
        .environment(\.tokens, tokens)
        .background(tokens.background ?? Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea()
    }
}

/// A titled card on a page.
struct PageSection<Content: View>: View {
    @Environment(\.tokens) private var tokens
    let title: String
    var note: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline).foregroundStyle(tokens.load).accessibilityAddTraits(.isHeader)
                Spacer()
                if let note { Text(note).font(.callout).foregroundStyle(.secondary) }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 14)
    }
}

/// One line of a table: a name, an optional bar, and a value.
struct FactRow: View {
    let title: String
    let value: String
    var fraction: Double?
    var color = Color.primary
    var icon: NSImage?
    var body: some View {
        HStack(spacing: 12) {
            if let icon { AppIcon(image: icon) }
            Text(title).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            if let fraction { Meter(fraction: fraction, color: color).frame(width: 150) }
            Text(value).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 76, alignment: .trailing)
        }
        .spoken(title, value == Format.missing ? "Unavailable" : value)
    }
}

/// Rows separated by hairlines.
struct RowStack<Content: View>: View {
    let tokens: StyleTokens
    @ViewBuilder let content: Content
    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    row.padding(.vertical, 7)
                    if row.id != rows.last?.id { Rectangle().fill(tokens.hairline).frame(height: 1) }
                }
            }
        }
    }
}
