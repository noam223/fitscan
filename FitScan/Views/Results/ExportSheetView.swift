import PDFKit
import SwiftUI

struct ExportSheetView: View {
    let project: Project
    var roomId: UUID? = nil
    var wallId: UUID? = nil

    private enum Format { case pdf, json }
    @Environment(\.dismiss) private var dismiss
    @State private var format = Format.pdf
    @State private var file: ExportFile?
    @State private var errorMessage: String?

    var body: some View {
        let selection = ExportScope(project: project, roomId: roomId, wallId: wallId, measuredOnly: format == .pdf)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Field.gap) {
                    Text(project.name).font(.title2.bold())
                    Picker("report.format", selection: $format) {
                        Text(verbatim: "PDF").tag(Format.pdf)
                        Text(verbatim: "JSON").tag(Format.json)
                    }.pickerStyle(.segmented)
                    Text(format == .pdf ? String(localized: "report.pdf") : String(localized: "report.json"))
                        .font(.subheadline).foregroundStyle(.secondary)
                    summary(selection)
                    if let file, file.label == (format == .pdf ? "PDF" : "JSON") {
                        if format == .pdf {
                            ReportPreview(url: file.url)
                                .frame(height: 410)
                                .clipShape(RoundedRectangle(cornerRadius: Field.radius))
                                .accessibilityLabel(Text("report.title"))
                        } else {
                            jsonSummary(selection)
                        }
                    } else if let errorMessage {
                        FieldNotice(text: errorMessage, warning: true)
                        Button("scan.retry") { Task { await prepare(format) } }
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }.padding(Field.inset)
            }
            .fieldBackground()
            .navigationTitle("report.preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("common.close") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let file, file.label == (format == .pdf ? "PDF" : "JSON") {
                    ShareLink(item: file.url) {
                        Label("\(String(localized: "results.share")) \(file.label)", systemImage: "square.and.arrow.up")
                    }.buttonStyle(FieldButtonStyle()).fieldBar()
                }
            }
            .task(id: format) { await prepare(format) }
        }
    }

    @ViewBuilder
    private func summary(_ selection: ExportScope) -> some View {
        let walls = selection.rooms.flatMap(\.walls)
        Text(String(format: String(localized: "report.counts"), selection.rooms.count, walls.count))
            .font(.headline.monospacedDigit())
        if walls.contains(where: \.isDemo) {
            FieldNotice(text: String(localized: "demo.note"), warning: true)
        }
        if walls.contains(where: { !$0.isDemo && (!$0.isScanned || $0.needsReview) }) {
            FieldNotice(text: String(localized: "results.review"), warning: true)
        }
    }

    private func jsonSummary(_ selection: ExportScope) -> some View {
        LazyVStack(alignment: .leading, spacing: Field.gap) {
            Text(verbatim: "FitScan · schemaVersion \(FitScanExportDocument.schemaVersion)")
                .font(.footnote.monospaced()).foregroundStyle(Field.accent)
            ForEach(selection.rooms) { room in
                Text(room.name).font(.headline)
                ForEach(room.walls) { wall in
                    Divider()
                    Text(wall.label).font(.subheadline.bold())
                    field("walls.width", wall.width)
                    field("walls.height", wall.height)
                    if wall.depth.isMeasured { field("walls.depth", wall.depth) }
                }
            }
        }.fieldPanel()
    }

    @ViewBuilder
    private func field(_ title: LocalizedStringKey, _ dimension: DimensionMm) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            LabeledContent(title, value: MeasurementFormatterUtil.shared.dimension(dimension))
                .font(.subheadline.monospacedDigit())
            if dimension.isMeasured {
                Text("\(dimension.sourceLabel) · \(String(localized: "walls.confidence")): \(dimension.confidenceLabel)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.accessibilityElement(children: .combine)
    }

    @MainActor
    private func prepare(_ requested: Format) async {
        errorMessage = nil
        file = nil
        do {
            let result = try await Task.detached(priority: .userInitiated) { [project, roomId, wallId] in
                switch requested {
                case .pdf:
                    let url = try ExportService.exportPDF(project: project, roomId: roomId, wallId: wallId)
                    return ExportFile(url: url, label: "PDF")
                case .json:
                    let url = try ExportService.exportJSON(project: project, roomId: roomId, wallId: wallId)
                    return ExportFile(url: url, label: "JSON")
                }
            }.value
            if !Task.isCancelled && requested == format { file = result }
        } catch {
            if !Task.isCancelled && requested == format { errorMessage = error.localizedDescription }
        }
    }
}

private struct ReportPreview: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.document = PDFDocument(url: url)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
}
