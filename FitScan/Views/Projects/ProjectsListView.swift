import SwiftUI

struct ProjectsListView: View {
    @Environment(ProjectStore.self) private var store
    @State private var showNewProject = false

    var body: some View {
        Group {
            if store.projects.isEmpty {
                ContentUnavailableView {
                    Label(String(localized: "projects.empty.title"), systemImage: "folder.badge.plus")
                } description: {
                    Text("projects.empty.subtitle")
                } actions: {
                    Button(String(localized: "projects.new")) {
                        showNewProject = true
                    }
                    .buttonStyle(.borderedProminent)
                    Button(String(localized: "projects.seed_demo")) {
                        _ = store.seedDemoProject()
                    }
                }
            } else {
                List {
                    ForEach(store.projects) { project in
                        NavigationLink(value: project.id) {
                            ProjectRowView(project: project)
                        }
                    }
                    .onDelete(perform: delete)
                }
            }
        }
        .navigationTitle(String(localized: "projects.title"))
        .navigationDestination(for: UUID.self) { projectId in
            if let project = store.project(id: projectId) {
                ProjectDetailView(projectId: project.id)
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showNewProject = true
                } label: {
                    Label(String(localized: "projects.new"), systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showNewProject) {
            ProjectEditorView(mode: .create)
        }
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            store.deleteProject(id: store.projects[index].id)
        }
    }
}

private struct ProjectRowView: View {
    let project: Project

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(project.name)
                .font(.headline)
            if let client = project.clientName, !client.isEmpty {
                Text(client)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Text(
                String(
                    format: String(localized: "projects.rooms_count"),
                    locale: .current,
                    project.rooms.count
                )
            )
            .font(.caption)
            .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }
}

#Preview {
    NavigationStack {
        ProjectsListView()
    }
    .environment(ProjectStore())
}
