import SwiftUI

struct WallDetailView: View {
    let projectId: UUID
    let roomId: UUID
    let wallId: UUID

    private enum Editor: Int, Identifiable {
        case name, dimensions, skirting, cabinet, export
        var id: Int { rawValue }
    }

    @Environment(ProjectStore.self) private var store
    @State private var editor: Editor?
    @State private var scanning = false

    var body: some View {
        if let wall = store.wall(projectId: projectId, roomId: roomId, wallId: wallId) {
            ScrollView {
                VStack(alignment: .leading, spacing: Field.inset) {
                    if wall.isDemo {
                        FieldNotice(text: String(localized: "demo.note"), warning: true)
                    }
                    if wall.isScanned {
                        DimensionReadings(width: wall.width, height: wall.height, depth: wall.depth)
                        if wall.needsReview && !wall.isDemo {
                            FieldNotice(text: String(localized: "results.review"), warning: true)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: Field.gap) {
                            Label(LocalizedStringKey(wall.kind.localizationKey), systemImage: "viewfinder")
                                .font(.headline).foregroundStyle(Field.mint)
                            Text("walls.not_scanned").font(.title2.bold())
                            FieldScale().foregroundStyle(Field.mint)
                        }.foregroundStyle(.white).fieldPanel(dark: true)
                    }
                    Button {
                        editor = .dimensions
                    } label: {
                        Label(wall.isScanned ? String(localized: "walls.edit_dimensions") :
                                String(localized: "results.input"), systemImage: "pencil.and.ruler")
                            .frame(minHeight: 44)
                    }
                    if wall.hasCompleteDimensions {
                        VStack(alignment: .leading, spacing: Field.gap) {
                            Text("rooms.schematic.elevation").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                            WallElevationSchematic(wall: wall, interactive: true)
                            Text("rooms.schematic.elevation.note").font(.footnote).foregroundStyle(.secondary)
                        }.fieldPanel()
                        cabinetPanel(wall)
                    }
                    if !wall.profileSamples.isEmpty {
                        ProfileChartView(wall: wall)
                    }
                    VStack(alignment: .leading, spacing: Field.gap) {
                        Text("walls.skirting").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                        SkirtingSection(info: wall.skirting)
                        Button("results.skirting.check") { editor = .skirting }
                            .frame(minHeight: 44)
                    }.fieldPanel()
                    if let capture = wall.capture {
                        captureDetails(capture)
                    }
                }.padding(Field.inset)
            }
            .fieldBackground()
            .navigationTitle(wall.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Menu {
                    Button("common.edit") { editor = .name }
                    if wall.isScanned {
                        Button("results.rescan") { scanning = true }
                        Button("results.export") { editor = .export }
                    }
                } label: {
                    Label("common.edit", systemImage: "ellipsis.circle")
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Group {
                    if wall.hasCompleteDimensions {
                        Button { editor = .export } label: {
                            Label("results.export", systemImage: "square.and.arrow.up")
                        }
                    } else {
                        Button { scanning = true } label: {
                            Label("walls.scan", systemImage: "camera.viewfinder")
                        }
                    }
                }.buttonStyle(FieldButtonStyle()).fieldBar()
            }
            .fullScreenCover(isPresented: $scanning) {
                ScanFlowView(projectId: projectId, roomId: roomId, wallId: wallId)
            }
            .sheet(item: $editor) { destination in
                switch destination {
                case .name: WallEditorView(projectId: projectId, roomId: roomId, mode: .edit(wall))
                case .dimensions: DimensionOverrideView(projectId: projectId, wall: wall)
                case .skirting: SkirtingEditorView(projectId: projectId, wall: wall)
                case .cabinet: CabinetEditorView(projectId: projectId, wall: wall)
                case .export:
                    if let project = store.project(id: projectId) {
                        ExportSheetView(project: project, roomId: roomId, wallId: wallId)
                    }
                }
            }
        } else {
            ContentUnavailableView("common.error", systemImage: "exclamationmark.triangle")
        }
    }

    private func cabinetPanel(_ wall: Wall) -> some View {
        VStack(alignment: .leading, spacing: Field.gap) {
            Text("walls.cabinet").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            if let cabinet = wall.cabinet {
                LabeledContent("walls.cabinet.width",
                               value: MeasurementFormatterUtil.shared.formatMm(cabinet.widthMm))
                    .font(.subheadline.monospacedDigit())
                CabinetFitSummary(plan: ClosurePlan(readings: WallBandReadings(wall: wall), cabinet: cabinet))
            } else {
                Text("walls.cabinet.help").font(.subheadline).foregroundStyle(.secondary)
            }
            Button(wall.cabinet == nil ? "walls.cabinet.plan" : "walls.cabinet.edit") { editor = .cabinet }
                .frame(minHeight: 44)
        }.fieldPanel()
    }

    private func captureDetails(_ capture: CaptureMetadata) -> some View {
        DisclosureGroup("walls.capture") {
            VStack(spacing: Field.gap) {
                LabeledContent("walls.capture.device", value: capture.deviceModel)
                LabeledContent("walls.capture.ios", value: capture.iosVersion)
                if let duration = capture.scanDurationSeconds {
                    LabeledContent("walls.capture.duration",
                                   value: String(format: String(localized: "results.capture.duration"), Int(duration.rounded())))
                }
                if let triangles = capture.meshTriangleCount {
                    LabeledContent("walls.capture.triangles", value: triangles.formatted())
                }
                LabeledContent("walls.capture.time", value: DateFormatters.medium.string(from: capture.capturedAt))
            }.font(.subheadline).padding(.top, 8)
        }.fieldPanel()
    }
}
