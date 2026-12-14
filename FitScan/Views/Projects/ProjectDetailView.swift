import SwiftUI

struct ProjectDetailView: View {
    let projectId: UUID
    @Environment(ProjectStore.self) private var store
    @State private var showNewRoom = false
    @State private var showEditProject = false
    @State private var showExport = false
    @State private var createdRoom: UUID?
    @State private var selectedRoom: UUID?

    var body: some View {
        if let project = store.project(id: projectId) {
            content(project)
        } else {
            ContentUnavailableView("common.error", systemImage: "exclamationmark.triangle")
        }
    }

    private func content(_ project: Project) -> some View {
        let progress = WorkspaceProgress(project.rooms)
        let rooms = project.rooms.sorted { $0.updatedAt > $1.updatedAt }
        return List {
            Section {
                WorkspacePanel(
                    context: String(format: String(localized: "projects.rooms_count"), locale: .current, Int64(rooms.count)),
                    symbol: "square.grid.2x2",
                    title: project.name,
                    detail: rooms.isEmpty ? String(localized: "rooms.empty.subtitle") : project.clientName,
                    progress: progress
                )
                .workspaceHeader()
            }
            if !rooms.isEmpty {
                Section("rooms.title") {
                    ForEach(rooms) { room in
                        NavigationLink {
                            RoomDetailView(projectId: projectId, roomId: room.id)
                        } label: {
                            WorkspaceRow(title: room.name, detail: room.floorLevel,
                                         progress: WorkspaceProgress([room]), emptyHint: "rooms.start")
                        }
                        .workspaceDelete("rooms.delete", name: room.name, message: "rooms.delete.warning") {
                            store.deleteRoom(projectId: projectId, roomId: room.id)
                        }
                    }
                    Button { showNewRoom = true } label: {
                        Label("rooms.new", systemImage: "plus").frame(minHeight: 44)
                    }
                }
            }
            if project.address != nil || project.notes != nil || (rooms.isEmpty && project.clientName != nil) {
                Section {
                    if rooms.isEmpty, let client = project.clientName {
                        Label(client, systemImage: "person")
                    }
                    if let address = project.address { Label(address, systemImage: "mappin.and.ellipse") }
                    if let notes = project.notes { Label(notes, systemImage: "note.text") }
                }
                .font(.subheadline)
            }
        }
        .fieldBackground()
        .navigationTitle("projects.project")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { showEditProject = true } label: { Label("projects.edit", systemImage: "pencil") }
                Button { showExport = true } label: { Label("results.export", systemImage: "square.and.arrow.up") }
                    .disabled(!progress.canExport)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { nextAction(rooms) }
        .navigationDestination(item: $selectedRoom) { id in
            RoomDetailView(projectId: projectId, roomId: id)
        }
        .sheet(isPresented: $showNewRoom, onDismiss: {
            selectedRoom = createdRoom
            createdRoom = nil
        }) {
            RoomEditorView(projectId: projectId, mode: .create) { createdRoom = $0 }
        }
        .sheet(isPresented: $showExport) { ExportSheetView(project: project) }
        .sheet(isPresented: $showEditProject) {
            ProjectEditorView(mode: .edit(project))
        }
    }

    @ViewBuilder
    private func nextAction(_ rooms: [Room]) -> some View {
        if rooms.isEmpty {
            WorkspaceAction(title: "rooms.add_first", symbol: "plus") { showNewRoom = true }
        } else if let next = rooms.first(where: { $0.walls.isEmpty || !$0.walls.allSatisfy(\.hasCompleteDimensions) }) {
            WorkspaceAction(title: "rooms.continue", symbol: "arrow.forward", target: next.name) {
                selectedRoom = next.id
            }
        } else if let next = rooms.first(where: { $0.walls.contains(where: \.needsReview) }) {
            WorkspaceAction(title: "rooms.review", symbol: "checklist", target: next.name) {
                selectedRoom = next.id
            }
        } else {
            WorkspaceAction(title: "projects.export", symbol: "square.and.arrow.up") { showExport = true }
        }
    }
}
