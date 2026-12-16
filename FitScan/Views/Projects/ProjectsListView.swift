import SwiftUI

struct ProjectsListView: View {
    @Environment(ProjectStore.self) private var store
    @State private var showNewProject = false
    @State private var showRuler = false
    @State private var showCalibration = false
    @State private var createdProject: UUID?
    @State private var selectedProject: UUID?

    var body: some View {
        let projects = store.projects.sorted { $0.updatedAt > $1.updatedAt }
        List {
            Section {
                Button { showRuler = true } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("ruler.title")
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text("ruler.menu_subtitle")
                                .font(Field.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } icon: {
                        Image(systemName: "ruler")
                            .font(.title3)
                            .foregroundStyle(Field.mint)
                    }
                    .frame(minHeight: 52)
                }
                .buttonStyle(.plain)
                Button { showCalibration = true } label: {
                    Label("ruler.calibration.open", systemImage: "chart.xyaxis.line")
                        .frame(minHeight: 44)
                }
            } header: {
                Text("ruler.menu_section")
            } footer: {
                Text("ruler.menu_footer")
            }

            if let recent = projects.first {
                Section {
                    Button { selectedProject = recent.id } label: {
                        WorkspacePanel(
                            context: String(localized: "projects.resume"),
                            symbol: "clock.arrow.circlepath",
                            title: recent.name,
                            detail: metadata(recent),
                            progress: WorkspaceProgress(recent.rooms),
                            opensProject: true
                        )
                    }
                    .buttonStyle(.plain)
                    .workspaceHeader()
                    .workspaceDelete("projects.delete", name: recent.name, message: "projects.delete.warning") {
                        store.deleteProject(id: recent.id)
                    }
                }
                if projects.count > 1 {
                    Section("projects.others") {
                        ForEach(projects.dropFirst()) { project in
                            // The project can move into the resume slot while its detail is open.
                            Button { selectedProject = project.id } label: {
                                HStack {
                                    WorkspaceRow(title: project.name, detail: metadata(project),
                                                 progress: WorkspaceProgress(project.rooms),
                                                 emptyHint: project.rooms.isEmpty ? "rooms.add_first" : "rooms.start")
                                    Spacer()
                                    Image(systemName: "chevron.forward")
                                        .font(.footnote.bold()).foregroundStyle(.secondary)
                                        .accessibilityHidden(true)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .workspaceDelete("projects.delete", name: project.name, message: "projects.delete.warning") {
                                store.deleteProject(id: project.id)
                            }
                        }
                    }
                }
            } else {
                Section {
                    WorkspacePanel(context: String(localized: "projects.offline"), symbol: "iphone",
                                   title: String(localized: "projects.empty.title"),
                                   detail: String(localized: "projects.empty.subtitle"))
                        .workspaceHeader()
                }
            }
            Section {
                Button { selectedProject = store.seedDemoProject().id } label: {
                    Label("projects.seed_demo", systemImage: "square.stack.3d.up")
                        .frame(minHeight: 44)
                }
            } footer: {
                if projects.isEmpty { Text("projects.demo_hint") }
            }
        }
        .fieldBackground()
        .navigationTitle("app.name")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            WorkspaceAction(title: "projects.new", symbol: "plus") { showNewProject = true }
        }
        .navigationDestination(item: $selectedProject) { id in
            ProjectDetailView(projectId: id)
        }
        .fullScreenCover(isPresented: $showRuler) {
            RulerFlowView()
        }
        .sheet(isPresented: $showCalibration) {
            RulerCalibrationView(pending: nil)
        }
        .sheet(isPresented: $showNewProject, onDismiss: {
            selectedProject = createdProject
            createdProject = nil
        }) {
            ProjectEditorView(mode: .create) { createdProject = $0 }
        }
    }

    private func metadata(_ project: Project) -> String {
        var parts: [String] = []
        if let client = project.clientName { parts.append(client) }
        parts.append(String(format: String(localized: "projects.rooms_count"),
                            locale: .current, Int64(project.rooms.count)))
        parts.append(project.updatedAt.formatted(date: .abbreviated, time: .shortened))
        return parts.joined(separator: " · ")
    }
}

#Preview {
    NavigationStack {
        ProjectsListView()
    }
    .environment(ProjectStore())
}
