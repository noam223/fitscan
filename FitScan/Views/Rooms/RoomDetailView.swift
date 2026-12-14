import SwiftUI

struct RoomDetailView: View {
    let projectId: UUID
    let roomId: UUID

    @Environment(ProjectStore.self) private var store
    @State private var showNewWall = false
    @State private var showEditRoom = false
    @State private var wallToScan: Wall?
    @State private var showExport = false
    @State private var scanID: UUID?
    @State private var selectedWall: UUID?

    var body: some View {
        if let project = store.project(id: projectId),
           let room = project.rooms.first(where: { $0.id == roomId }) {
            content(room, in: project)
        } else {
            ContentUnavailableView("common.error", systemImage: "exclamationmark.triangle")
        }
    }

    private func content(_ room: Room, in project: Project) -> some View {
        let progress = WorkspaceProgress([room])
        return List {
            Section {
                WorkspacePanel(context: project.name, symbol: "folder",
                               title: room.name,
                               detail: room.walls.isEmpty ? String(localized: "rooms.first_scan") : room.floorLevel,
                               progress: progress)
                    .workspaceHeader()
            }
            Section {
                RoomSchematicView(walls: room.walls) { selectedWall = $0 }
                    .workspaceHeader()
            }
            Section("walls.title") {
                ForEach(room.walls) { wall in
                    NavigationLink {
                        WallDetailView(projectId: projectId, roomId: roomId, wallId: wall.id)
                    } label: {
                        WallRowView(wall: wall)
                    }
                    .workspaceDelete("walls.delete", name: wall.label, message: "rooms.delete_wall.warning") {
                        store.deleteWall(projectId: projectId, roomId: roomId, wallId: wall.id)
                    }
                }
                if !room.walls.isEmpty && room.walls.allSatisfy(\.isScanned) {
                    Button { scanNewWall(in: room) } label: {
                        Label("rooms.scan_new", systemImage: "camera.viewfinder").frame(minHeight: 44)
                    }
                }
                Button { showNewWall = true } label: {
                    Label("rooms.plan_wall", systemImage: "plus").frame(minHeight: 44)
                }
            }
            if let notes = room.notes {
                Section { Label(notes, systemImage: "note.text").font(.subheadline) }
            }
        }
        .fieldBackground()
        .navigationTitle("rooms.room")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { showEditRoom = true } label: { Label("rooms.edit", systemImage: "pencil") }
                Button { showExport = true } label: { Label("results.export", systemImage: "square.and.arrow.up") }
                    .disabled(!progress.canExport)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { nextAction(room) }
        .navigationDestination(item: $selectedWall) { id in
            WallDetailView(projectId: projectId, roomId: roomId, wallId: id)
        }
        .sheet(isPresented: $showEditRoom) { RoomEditorView(projectId: projectId, mode: .edit(room)) }
        .sheet(isPresented: $showNewWall) {
            WallEditorView(projectId: projectId, roomId: roomId, mode: .create)
        }
        .fullScreenCover(item: $wallToScan, onDismiss: openScanResult) { wall in
            ScanFlowView(projectId: projectId, roomId: roomId, wallId: wall.id)
        }
        .sheet(isPresented: $showExport) {
            ExportSheetView(project: project, roomId: roomId)
        }
    }

    @ViewBuilder
    private func nextAction(_ room: Room) -> some View {
        if room.walls.isEmpty {
            WorkspaceAction(title: "walls.scan", symbol: "camera.viewfinder") {
                scanNewWall(in: room)
            }
        } else if let pending = room.walls.first(where: { !$0.isScanned }) {
            WorkspaceAction(title: "walls.scan", symbol: "camera.viewfinder", target: pending.label) {
                scan(pending)
            }
        } else if let check = room.walls.first(where: { !$0.hasCompleteDimensions })
                    ?? room.walls.first(where: \.needsReview) {
            WorkspaceAction(title: "rooms.review_wall", symbol: "checklist", target: check.label) {
                selectedWall = check.id
            }
        } else {
            WorkspaceAction(title: "rooms.export", symbol: "square.and.arrow.up") { showExport = true }
        }
    }

    private func scanNewWall(in room: Room) {
        let label = WallEditorView.suggestedLabel(for: .fullWall, walls: room.walls)
        if let wall = store.addWall(projectId: projectId, roomId: roomId, label: label) {
            scan(wall)
        }
    }

    private func scan(_ wall: Wall) {
        scanID = wall.id
        wallToScan = wall
    }

    private func openScanResult() {
        defer { scanID = nil }
        if let scanID, store.wall(projectId: projectId, roomId: roomId, wallId: scanID)?.isScanned == true {
            selectedWall = scanID
        }
    }
}

private struct WallRowView: View {
    let wall: Wall

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(LocalizedStringKey(wall.kind.localizationKey)).font(.caption).foregroundStyle(.secondary)
            Text(wall.label).font(.headline)
            if wall.isScanned {
                reading("walls.width", wall.width)
                reading("walls.height", wall.height)
                reading("walls.depth", wall.depth)
                if wall.needsReview {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(Field.caption).foregroundStyle(Field.amber)
                }
            } else {
                Label("walls.not_scanned", systemImage: "viewfinder")
                    .font(Field.caption).foregroundStyle(Field.accent)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private var warning: String {
        var parts: [String] = []
        if wall.isDemo { parts.append(String(localized: "rooms.demo")) }
        if wall.hasManualEdits { parts.append(String(localized: "rooms.manual")) }
        if !wall.hasCompleteDimensions { parts.append(String(localized: "rooms.partial")) }
        parts.append(String(localized: "rooms.check"))
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func reading(_ label: LocalizedStringKey, _ dimension: DimensionMm) -> some View {
        if dimension.isMeasured {
            let value = MeasurementFormatterUtil.shared.dimension(dimension)
            let confidence = String(format: String(localized: "rooms.confidence"), dimension.confidenceLabel)
            VStack(alignment: .leading, spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    HStack { Text(label); Text(value).bold() }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading) {
                        Text(label)
                        Text(value).bold()
                    }
                }
                .font(.subheadline.monospacedDigit())
                Text([dimension.sourceLabel, confidence].joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(dimension.confidence == .low ? Field.amber : Color.secondary)
            }
        }
    }
}
