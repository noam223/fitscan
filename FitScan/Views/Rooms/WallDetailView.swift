import SwiftUI

struct WallDetailView: View {
    let projectId: UUID
    let roomId: UUID
    let wallId: UUID

    @Environment(ProjectStore.self) private var store
    @State private var showScan = false
    @State private var showEdit = false
    @State private var showOverride = false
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
            Section(String(localized: "results.dimensions")) {
                DimensionRow(titleKey: "walls.width", dimension: wall.width)
                DimensionRow(titleKey: "walls.height", dimension: wall.height)
                if wall.depth.isMeasured {
                    DimensionRow(titleKey: "walls.depth", dimension: wall.depth)
                }
                LabeledContent(String(localized: "walls.confidence")) {
                    Text(LocalizedStringKey(wall.width.confidence.localizationKey))
                }
            }

            if !wall.profileSamples.isEmpty {
                Section(String(localized: "walls.profile")) {
                    ProfileChartView(samples: wall.profileSamples)
                        .frame(height: 140)
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                }
            }

            Section(String(localized: "walls.skirting")) {
                if wall.skirting.present {
                    LabeledContent(String(localized: "walls.skirting.present")) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                    if let h = wall.skirting.heightMm {
                        LabeledContent(String(localized: "walls.skirting.height")) {
                            Text(MeasurementFormatterUtil.shared.formatMm(h))
                        }
                    }
                    if let t = wall.skirting.thicknessMm {
                        LabeledContent(String(localized: "walls.skirting.thickness")) {
                            Text(MeasurementFormatterUtil.shared.formatMm(t))
                        }
                    }
                    if let c = wall.skirting.clearanceHintMm {
                        LabeledContent(String(localized: "walls.skirting.clearance")) {
                            Text(MeasurementFormatterUtil.shared.formatMm(c))
                        }
                    }
                } else {
                    Text(String(localized: "walls.not_scanned"))
                        .foregroundStyle(.secondary)
                }
            }

            if let capture = wall.capture {
                Section {
                    LabeledContent("Device", value: capture.deviceModel)
                    LabeledContent("iOS", value: capture.iosVersion)
                    if let duration = capture.scanDurationSeconds {
                        LabeledContent("Scan", value: String(format: "%.0fs", duration))
                    }
                    LabeledContent("Time", value: DateFormatters.medium.string(from: capture.capturedAt))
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
            let maxX = sorted.map(\.xMm).max() ?? 1
            let maxDev = max(abs(sorted.map(\.deviationMm).max() ?? 1), abs(sorted.map(\.deviationMm).min() ?? 1), 1)

            ZStack {
                // Zero line (best-fit plane)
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
