import SwiftUI

/// Coverage counts width + height, independently of whether the readings can be trusted.
struct WorkspaceProgress {
    private(set) var total = 0
    private(set) var measured = 0
    private(set) var review = 0
    private(set) var hasDemo = false
    private(set) var canExport = false

    init(_ rooms: [Room]) {
        for room in rooms {
            for wall in room.walls {
                total += 1
                if wall.hasCompleteDimensions { measured += 1 }
                if wall.needsReview { review += 1 }
                if wall.isDemo { hasDemo = true }
                if wall.isScanned { canExport = true }
            }
        }
    }

    var caption: String {
        String(format: String(localized: "rooms.coverage"), locale: .current, Int64(measured), Int64(total))
    }

    var flags: String {
        var parts: [String] = []
        if total > measured {
            parts.append(String(format: String(localized: "rooms.pending"), locale: .current, Int64(total - measured)))
        }
        if review > 0 {
            parts.append(String(format: String(localized: "rooms.review_count"), locale: .current, Int64(review)))
        }
        if hasDemo { parts.append(String(localized: "rooms.demo")) }
        return parts.joined(separator: " · ")
    }
}

struct WorkspacePanel: View {
    let context: String
    let symbol: String
    let title: String
    var detail: String?
    var progress: WorkspaceProgress?
    var opensProject = false

    var body: some View {
        VStack(alignment: .leading, spacing: Field.gap) {
            HStack {
                Label(context, systemImage: symbol)
                Spacer(minLength: Field.gap)
                if opensProject {
                    Image(systemName: "arrow.forward").accessibilityHidden(true)
                }
            }
            .font(Field.caption).foregroundStyle(Field.mint)
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail).font(.subheadline).foregroundStyle(.white.opacity(0.84))
            }
            FieldScale().foregroundStyle(Field.mint.opacity(0.65))
            if let progress, progress.total > 0 {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Field.gap) { reading(progress) }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 4) { reading(progress) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(progress.caption))
                ProgressView(value: Double(progress.measured), total: Double(progress.total))
                    .tint(Field.mint).environment(\.colorScheme, .dark).accessibilityHidden(true)
                if !progress.flags.isEmpty {
                    Text(progress.flags).font(Field.caption.monospacedDigit())
                }
            }
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(.white)
        .fieldPanel(dark: true)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func reading(_ progress: WorkspaceProgress) -> some View {
        Text(verbatim: "\u{2066}\(progress.measured) / \(progress.total)\u{2069}")
            .font(Field.reading).foregroundStyle(Field.mint)
        Text("rooms.measured").font(Field.caption)
    }
}

struct WorkspaceRow: View {
    let title: String
    var detail: String?
    let progress: WorkspaceProgress
    let emptyHint: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.headline)
            if let detail {
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            if progress.total == 0 {
                Text(emptyHint).font(Field.caption).foregroundStyle(Field.accent)
            } else {
                Text(progress.caption).font(Field.caption.monospacedDigit())
                if !progress.flags.isEmpty {
                    Text(progress.flags).font(.footnote.monospacedDigit())
                        .foregroundStyle(progress.review > 0 ? Field.amber : Field.accent)
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

struct WorkspaceAction: View {
    let title: LocalizedStringKey
    let symbol: String
    var target: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Label(title, systemImage: symbol)
                if let target {
                    Text(target).font(.subheadline).lineLimit(1)
                }
            }
        }
        .buttonStyle(FieldButtonStyle())
        .fieldBar()
    }
}

extension View {
    func workspaceHeader() -> some View {
        listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    func workspaceDelete(_ title: LocalizedStringKey, name: String, message: LocalizedStringKey,
                         perform: @escaping () -> Void) -> some View {
        modifier(WorkspaceDelete(title: title, name: name, message: message, perform: perform))
    }
}

private struct WorkspaceDelete: ViewModifier {
    let title: LocalizedStringKey
    let name: String
    let message: LocalizedStringKey
    let perform: () -> Void
    @State private var confirming = false

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                // A destructive swipe role would optimistically remove the row before confirmation.
                Button { confirming = true } label: { Label(title, systemImage: "trash") }
                    .tint(.red)
            }
            .contextMenu {
                Button(role: .destructive) { confirming = true } label: { Label(title, systemImage: "trash") }
            }
            .sensoryFeedback(.warning, trigger: confirming) { _, isShowing in isShowing }
            .alert(Text(title), isPresented: $confirming) {
                Button("common.cancel", role: .cancel) {}
                Button("common.delete", role: .destructive, action: perform)
            } message: {
                Text(verbatim: name) + Text(verbatim: "\n") + Text(message)
            }
    }
}
