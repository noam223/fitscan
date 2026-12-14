import SwiftUI
import UIKit

struct ExportSheetView: View {
    let project: Project
    var roomId: UUID? = nil
    var wallId: UUID? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var shareItem: ExportFile?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Button {
                    exportJSON()
                } label: {
                    Label(String(localized: "results.export_json"), systemImage: "doc.badge.gearshape")
                }
                Button {
                    exportPDF()
                } label: {
                    Label(String(localized: "results.export_pdf"), systemImage: "doc.richtext")
                }
            }
            .navigationTitle(String(localized: "results.export"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.close")) { dismiss() }
                }
            }
            .sheet(item: $shareItem) { file in
                ActivityView(activityItems: [file.url])
            }
            .alert(String(localized: "common.error"), isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button(String(localized: "common.ok"), role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func exportJSON() {
        do {
            let url = try ExportService.exportJSON(project: project, roomId: roomId, wallId: wallId)
            shareItem = ExportFile(url: url, label: "JSON")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func exportPDF() {
        do {
            let url = try ExportService.exportPDF(project: project, roomId: roomId, wallId: wallId)
            shareItem = ExportFile(url: url, label: "PDF")
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct ActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
