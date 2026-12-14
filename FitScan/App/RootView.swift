import SwiftUI

struct RootView: View {
    @Environment(ProjectStore.self) private var store

    var body: some View {
        NavigationStack {
            if store.loadFailed {
                ContentUnavailableView {
                    Label("store.load.title", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text("store.load.help")
                } actions: {
                    Button("scan.retry") { store.load() }
                        .buttonStyle(.borderedProminent)
                }
            } else if store.isLoaded {
                ProjectsListView()
            } else {
                ProgressView()
            }
        }
        .tint(Field.accent)
        .safeAreaInset(edge: .top, spacing: 0) {
            if store.lastError != nil && !store.loadFailed {
                VStack(alignment: .leading) {
                    FieldNotice(text: String(localized: "store.unsaved"), warning: true)
                    Button("scan.retry") { store.persist() }
                        .frame(minHeight: 44)
                }
                .fieldBar()
            }
        }
    }
}

#Preview {
    RootView()
        .environment(AppState().store)
}
