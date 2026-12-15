import SwiftUI
import UIKit

@MainActor
struct ScanFlowView: View {
    let projectId: UUID
    let roomId: UUID
    let wallId: UUID

    @Environment(ProjectStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var session = ScanSession()
    @State private var confirmReplacement = false

    private var wall: Wall? {
        store.wall(projectId: projectId, roomId: roomId, wallId: wallId)
    }

    private var finished: Bool {
        if case .finished = session.phase { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            Group {
                switch session.phase {
                case .finished(let result):
                    review(result)
                case .failed(let message):
                    failure(message)
                default:
                    ScanGuide(session: session)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .fieldBackground()
            .navigationTitle(session.usesMockData
                ? String(localized: "scan.mock.title")
                : String(localized: "scan.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("scan.cancel") {
                        session.cancel()
                        dismiss()
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(Field.mint)
        .onAppear {
            if session.phase == .idle { session.start() }
        }
        .onDisappear { session.cancel() }
        .sensoryFeedback(.success, trigger: finished) { _, isFinished in isFinished }
    }

    private func review(_ result: ScanResult) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Field.inset) {
                Label("scan.done", systemImage: "checkmark.circle")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Field.mint)
                    .accessibilityAddTraits(.isHeader)
                if let wall {
                    Text(wall.label).font(.title.bold())
                }
                if result.isMock {
                    FieldNotice(text: String(localized: "scan.mock_banner"), warning: true)
                }
                DimensionReadings(width: result.width, height: result.height, depth: result.depth)
                if result.width.confidence == .low || result.height.confidence == .low {
                    FieldNotice(text: String(localized: "scan.finished.low_confidence"), warning: true)
                }
                if !result.improvementTips.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("scan.finished.improve_title")
                            .font(.headline)
                        ForEach(result.improvementTips, id: \.self) { key in
                            Label(LocalizedStringKey(key), systemImage: "lightbulb")
                                .font(Field.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, 4)
                }
                if result.skirting.present, let clearance = result.skirting.clearanceHintMm {
                    FieldNotice(text: String(format: String(localized: "scan.finished.skirting"),
                                             locale: .current, clearance))
                }
                Button {
                    session.start()
                } label: {
                    Label("scan.retake", systemImage: "arrow.counterclockwise")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
            }
            .padding(Field.inset)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button {
                guard let wall else { return }
                if wall.isScanned || wall.capture != nil || wall.skirting != .none ||
                    !wall.profileSamples.isEmpty || !wall.measurements.isEmpty {
                    confirmReplacement = true
                } else {
                    save(result)
                }
            } label: {
                Text(result.isMock ? String(localized: "scan.mock.save") : String(localized: "scan.save"))
            }
            .disabled(wall == nil)
            .buttonStyle(FieldButtonStyle())
            .fieldBar()
            .confirmationDialog("scan.replace.title", isPresented: $confirmReplacement, titleVisibility: .visible) {
                Button("scan.replace.confirm", role: .destructive) { save(result) }
                Button("scan.cancel", role: .cancel) {}
            } message: {
                Text(result.isMock
                    ? String(localized: "scan.mock.replace")
                    : String(localized: "scan.replace.message"))
            }
        }
    }

    private func save(_ result: ScanResult) {
        store.applyScan(projectId: projectId, roomId: roomId, wallId: wallId, result: result)
        dismiss()
    }

    private func failure(_ message: String) -> some View {
        ContentUnavailableView {
            Label("scan.error.title", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            if session.needsCameraAccess, let settings = URL(string: UIApplication.openSettingsURLString) {
                Button("scan.settings") { openURL(settings) }
                    .buttonStyle(FieldButtonStyle())
            }
            Button("scan.retry") { session.start() }
                .buttonStyle(FieldButtonStyle())
        }
    }
}
