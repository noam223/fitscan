import SwiftUI

struct WallDetailView: View {
    let projectId: UUID
    let roomId: UUID
    let wallId: UUID

    @Environment(ProjectStore.self) private var store
    @State private var showScan = false
    @State private var showEdit = false
    @State private var showOverride = false
    @State private var showSkirting = false
    @State private var showExport = false

    private var wall: Wall? {
        store.wall(projectId: projectId, roomId: roomId, wallId: wallId)
    }

    var body: some View {
        Group {
            if let wall {
                content(wall)
            } else {
                ContentUnavailableView(String(localized: "common.error"), systemImage: "exclamationmark.triangle")
            }
        }
    }

    @ViewBuilder
    private func content(_ wall: Wall) -> some View {
        List {
            if wall.isScanned {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(MeasurementFormatterUtil.shared.dimension(wall.width)) × \(MeasurementFormatterUtil.shared.dimension(wall.height))")
                            .font(.title2.weight(.semibold).monospacedDigit())
                        if let sentence = wall.profileSummarySentence {
                            Text(sentence)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Section(String(localized: "results.dimensions")) {
                DimensionRow(titleKey: "walls.width", dimension: wall.width)
                DimensionRow(titleKey: "walls.height", dimension: wall.height)
                if wall.depth.isMeasured {
                    DimensionRow(titleKey: "walls.depth", dimension: wall.depth)
                }
                LabeledContent(String(localized: "walls.confidence")) {
                    Text(LocalizedStringKey(wall.width.confidence.localizationKey))
                }
                if !wall.isScanned {
                    Text("walls.not_scanned")
                        .foregroundStyle(.secondary)
                }
            }

            if !wall.profileSamples.isEmpty {
                Section {
                    ProfileChartView(samples: wall.profileSamples)
                        .frame(height: 150)
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 8, trailing: 16))
                    if let maxDev = wall.profileSamples.map({ abs($0.deviationMm) }).max() {
                        LabeledContent(String(localized: "walls.profile.max_deviation")) {
                            Text(MeasurementFormatterUtil.shared.formatMm(Int(maxDev.rounded())))
                                .monospacedDigit()
                        }
                    }
                } header: {
                    Text("walls.profile")
                } footer: {
                    Text("walls.profile.help")
                }
            }

            Section {
                if wall.skirting.present {
                    LabeledContent(String(localized: "walls.skirting.present")) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                    if let h = wall.skirting.heightMm {
                        LabeledContent(String(localized: "walls.skirting.height")) {
                            Text(MeasurementFormatterUtil.shared.formatMm(h))
                                .monospacedDigit()
                        }
                    }
                    if let t = wall.skirting.thicknessMm {
                        LabeledContent(String(localized: "walls.skirting.thickness")) {
                            Text(MeasurementFormatterUtil.shared.formatMm(t))
                                .monospacedDigit()
                        }
                    }
                    if let c = wall.skirting.clearanceHintMm {
                        LabeledContent(String(localized: "walls.skirting.clearance")) {
                            Text(MeasurementFormatterUtil.shared.formatMm(c))
                                .fontWeight(.semibold)
                                .monospacedDigit()
                        }
                    }
                } else {
                    Text("walls.skirting.none")
                        .foregroundStyle(.secondary)
                }
                Button(String(localized: "walls.skirting.edit")) {
                    showSkirting = true
                }
            } header: {
                Text("walls.skirting")
            }

            if let capture = wall.capture {
                Section(String(localized: "walls.capture")) {
                    LabeledContent(String(localized: "walls.capture.device"), value: capture.deviceModel)
                    LabeledContent(String(localized: "walls.capture.ios"), value: capture.iosVersion)
                    if let duration = capture.scanDurationSeconds {
                        LabeledContent(String(localized: "walls.capture.duration"), value: String(format: "%.0fs", duration))
                    }
                    if let triangles = capture.meshTriangleCount {
                        LabeledContent(String(localized: "walls.capture.triangles"), value: "\(triangles)")
                    }
                    LabeledContent(String(localized: "walls.capture.time"), value: DateFormatters.medium.string(from: capture.capturedAt))
                }
            }
        }
        .navigationTitle(wall.label)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    showScan = true
                } label: {
                    Label(String(localized: "walls.scan"), systemImage: "camera.viewfinder")
                }
                Menu {
                    Button(String(localized: "walls.edit_dimensions")) { showOverride = true }
                    Button(String(localized: "walls.skirting.edit")) { showSkirting = true }
                    Button(String(localized: "common.edit")) { showEdit = true }
                    Button(String(localized: "results.export")) { showExport = true }
                        .disabled(!wall.isScanned)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .fullScreenCover(isPresented: $showScan) {
            ScanFlowView(projectId: projectId, roomId: roomId, wallId: wallId)
        }
        .sheet(isPresented: $showEdit) {
            WallEditorView(projectId: projectId, roomId: roomId, mode: .edit(wall))
        }
        .sheet(isPresented: $showOverride) {
            DimensionOverrideView(projectId: projectId, wall: wall)
        }
        .sheet(isPresented: $showSkirting) {
            SkirtingEditorView(projectId: projectId, wall: wall)
        }
        .sheet(isPresented: $showExport) {
            if let project = store.project(id: projectId) {
                ExportSheetView(project: project, roomId: roomId, wallId: wallId)
            }
        }
    }
}

private struct DimensionRow: View {
    let titleKey: LocalizedStringKey
    let dimension: DimensionMm

    var body: some View {
        LabeledContent(titleKey) {
            Text(MeasurementFormatterUtil.shared.dimension(dimension))
                .fontWeight(.semibold)
                .monospacedDigit()
        }
    }
}

struct ProfileChartView: View {
    let samples: [ProfileSample]

    var body: some View {
        GeometryReader { geo in
            let sorted = samples.sorted { $0.xMm < $1.xMm }
            let maxX = max(sorted.map(\.xMm).max() ?? 1, 1)
            let maxDev = max(abs(sorted.map(\.deviationMm).max() ?? 1), abs(sorted.map(\.deviationMm).min() ?? 1), 1)

            ZStack {
                Path { path in
                    let y = geo.size.height / 2
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: geo.size.width, y: y))
                }
                .stroke(Color.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                Path { path in
                    for (index, sample) in sorted.enumerated() {
                        let x = CGFloat(sample.xMm / maxX) * geo.size.width
                        let y = geo.size.height / 2 - CGFloat(sample.deviationMm / maxDev) * (geo.size.height * 0.4)
                        if index == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                }
                .stroke(Color.accentColor, lineWidth: 2)
            }
        }
        .accessibilityLabel(Text("walls.profile"))
    }
}
