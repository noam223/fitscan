import SwiftUI

struct ProjectDetailView: View {
    let projectId: UUID
    @Environment(ProjectStore.self) private var store
    @State private var showNewRoom = false
    @State private var showEditProject = false

    private var project: Project? {
        store.project(id: projectId)
    }

    var body: some View {
        Group {
            if let project {
                content(project)
            } else {
                ContentUnavailableView(String(localized: "common.error"), systemImage: "exclamationmark.triangle")
            }
        }
    }

    @ViewBuilder
    private func content(_ project: Project) -> some View {
        Group {
            if project.rooms.isEmpty {
                ContentUnavailableView {
                    Label(String(localized: "rooms.empty.title"), systemImage: "door.left.hand.open")
                } description: {
                    Text("rooms.empty.subtitle")
                } actions: {
                    Button(String(localized: "rooms.new")) { showNewRoom = true }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                List {
                    Section {
                        if let client = project.clientName {
                            LabeledContent(String(localized: "projects.client"), value: client)
                        }
                        if let address = project.address {
                            LabeledContent(String(localized: "projects.address"), value: address)
                        }
                    }
                    Section(String(localized: "rooms.title")) {
                        ForEach(project.rooms) { room in
                            NavigationLink {
                                RoomDetailView(projectId: projectId, roomId: room.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(room.name).font(.headline)
                                    Text(
                                        String(
                                            format: String(localized: "rooms.walls_count"),
                                            locale: .current,
                                            room.walls.count
                                        )
                                    )
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .onDelete { offsets in
                            for index in offsets {
                                store.deleteRoom(projectId: projectId, roomId: project.rooms[index].id)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(project.name)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showNewRoom = true
                } label: {
                    Label(String(localized: "rooms.new"), systemImage: "plus")
                }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button(String(localized: "common.edit")) { showEditProject = true }
            }
        }
        .sheet(isPresented: $showNewRoom) {
            RoomEditorView(projectId: projectId, mode: .create)
        }
        .sheet(isPresented: $showEditProject) {
            ProjectEditorView(mode: .edit(project))
        }
    }
}
