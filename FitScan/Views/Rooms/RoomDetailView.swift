import SwiftUI

struct RoomDetailView: View {
    let projectId: UUID
    let roomId: UUID

    @Environment(ProjectStore.self) private var store
    @State private var showNewWall = false
    @State private var wallToScan: Wall?
    @State private var showExport = false

    private var room: Room? {
        store.room(projectId: projectId, roomId: roomId)
    }

    var body: some View {
        Group {
            if let room {
                content(room)
            } else {
                ContentUnavailableView(String(localized: "common.error"), systemImage: "exclamationmark.triangle")
            }
        }
    }

    @ViewBuilder
    private func content(_ room: Room) -> some View {
        Group {
            if room.walls.isEmpty {
                ContentUnavailableView {
                    Label(String(localized: "walls.empty.title"), systemImage: "square.dashed")
                } description: {
                    Text("walls.empty.subtitle")
                } actions: {
                    Button(String(localized: "walls.scan")) { startScanFlow(room: room) }
                        .buttonStyle(.borderedProminent)
                    Button(String(localized: "walls.new")) { showNewWall = true }
                }
            } else {
                List {
                    ForEach(room.walls) { wall in
                        NavigationLink {
                            WallDetailView(projectId: projectId, roomId: roomId, wallId: wall.id)
                        } label: {
                            WallRowView(wall: wall)
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            store.deleteWall(
                                projectId: projectId,
                                roomId: roomId,
                                wallId: room.walls[index].id
                            )
                        }
                    }
                }
            }
        }
        .navigationTitle(room.name)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    startScanFlow(room: room)
                } label: {
                    Label(String(localized: "walls.scan"), systemImage: "camera.viewfinder")
                }
                Button {
                    showNewWall = true
                } label: {
                    Label(String(localized: "walls.new"), systemImage: "plus")
                }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button(String(localized: "results.export")) { showExport = true }
                    .disabled(room.walls.filter(\.isScanned).isEmpty)
            }
        }
        .sheet(isPresented: $showNewWall) {
            WallEditorView(projectId: projectId, roomId: roomId, mode: .create)
        }
        .fullScreenCover(item: $wallToScan) { wall in
            ScanFlowView(projectId: projectId, roomId: roomId, wallId: wall.id)
        }
        .sheet(isPresented: $showExport) {
            if let project = store.project(id: projectId) {
                ExportSheetView(project: project, roomId: roomId)
            }
        }
    }

    private func startScanFlow(room: Room) {
        if let existing = room.walls.first(where: { !$0.isScanned }) {
            wallToScan = existing
            return
        }
        let label = String(localized: "walls.placeholder")
        if let wall = store.addWall(projectId: projectId, roomId: roomId, label: "\(label) \(room.walls.count + 1)") {
            wallToScan = wall
        }
    }
}

private struct WallRowView: View {
    let wall: Wall
    private let formatter = MeasurementFormatterUtil.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(wall.label).font(.headline)
                Spacer()
                Text(LocalizedStringKey(wall.kind.localizationKey))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if wall.isScanned {
                Text("\(formatter.dimension(wall.width)) × \(formatter.dimension(wall.height))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text("walls.not_scanned")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }
}
