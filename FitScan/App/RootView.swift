import SwiftUI

struct RootView: View {
    var body: some View {
        NavigationStack {
            ProjectsListView()
        }
    }
}

#Preview {
    RootView()
        .environment(AppState())
        .environment(ProjectStore())
}
