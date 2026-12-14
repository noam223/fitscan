import SwiftUI

struct ScanFlowView: View {
    let projectId: UUID
    let roomId: UUID
    let wallId: UUID

    @Environment(ProjectStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var session = ScanSession()

    var body: some View {
        NavigationStack {
            ZStack {
                cameraOrPlaceholder
                VStack(spacing: 0) {
                    topBanners
                    Spacer()
                    bottomPanel
                }
            }
            .navigationTitle(String(localized: "scan.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "scan.cancel")) {
                        session.cancel()
                        dismiss()
                    }
                }
            }
            .onAppear {
                if case .idle = session.phase {
                    session.start()
                }
            }
            .onDisappear {
                session.cancel()
            }
        }
    }

    @ViewBuilder
    private var cameraOrPlaceholder: some View {
        if session.supportsHardwareScan {
            ARContainerView(controller: session.arController) { point in
                session.handleTap(at: point)
            }
            .ignoresSafeArea()
        } else {
            LinearGradient(
                colors: [
                    Color(red: 0.12, green: 0.18, blue: 0.22),
                    Color(red: 0.08, green: 0.12, blue: 0.14)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        }
    }

    @ViewBuilder
    private var topBanners: some View {
        VStack(spacing: 8) {
            if session.usesMockData || !session.supportsHardwareScan {
                banner(
                    String(localized: "scan.mock_banner"),
                    icon: "info.circle.fill",
                    color: .orange
                )
            }

            if case .capturing = session.phase, session.supportsHardwareScan {
                coverageBanner
            }

            if case .markEdges = session.phase {
                banner(
                    session.statusMessage ?? String(localized: "scan.mark_edges"),
                    icon: session.edgeStep == .needLeft ? "arrow.left.to.line" : "arrow.right.to.line",
                    color: .blue
                )
            }
        }
        .padding()
    }

    private var coverageBanner: some View {
        HStack {
            ProgressView(value: session.coverageScore)
                .tint(.green)
            Text("\(session.triangleCount) tris · \(Int(session.coverageScore * 100))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white)
        }
        .padding(12)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
    }

    private func banner(_ text: String, icon: String, color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.subheadline.weight(.medium))
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.92), in: RoundedRectangle(cornerRadius: 12))
            .foregroundStyle(.white)
    }

    private var bottomPanel: some View {
        VStack(spacing: 16) {
            phaseContent
            controls
        }
        .padding()
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial.opacity(session.supportsHardwareScan ? 1 : 0))
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch session.phase {
        case .idle, .coaching:
            coachingCard
        case .capturing:
            statusCard(String(localized: "scan.capturing"), systemImage: "wave.3.right", showProgress: true)
        case .markEdges:
            if session.usesMockData {
                statusCard(String(localized: "scan.mark_edges"), systemImage: "arrow.left.and.right", showProgress: false)
            } else {
                VStack(spacing: 8) {
                    Text(edgeInstruction)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                    edgeProgressDots
                }
            }
        case .sampleProfile:
            statusCard(String(localized: "scan.sample_profile"), systemImage: "chart.xyaxis.line", showProgress: true)
        case .finished(let result):
            finishedCard(result)
        case .failed(let message):
            VStack(spacing: 10) {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.body.weight(.medium))
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var edgeInstruction: String {
        switch session.edgeStep {
        case .needLeft: String(localized: "scan.mark_left")
        case .needRight: String(localized: "scan.mark_right")
        case .complete: String(localized: "scan.sample_profile")
        }
    }

    private var edgeProgressDots: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(session.leftHit != nil ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 10, height: 10)
            Circle()
                .fill(session.rightHit != nil ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 10, height: 10)
        }
    }

    private var coachingCard: some View {
        VStack(spacing: 12) {
            if !session.supportsHardwareScan {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 48))
                    .foregroundStyle(.white.opacity(0.9))
            }
            Text("scan.coaching")
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(session.supportsHardwareScan ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.white))
            if !session.supportsHardwareScan {
                Text("scan.no_lidar.message")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.75))

                Picker(String(localized: "scan.mock.scenario"), selection: $session.mockScenario) {
                    ForEach(MockScanScenario.allCases) { scenario in
                        Text(LocalizedStringKey(scenario.localizationKey)).tag(scenario)
                    }
                }
                .pickerStyle(.menu)
                .padding(.top, 4)
                .tint(.white)
            }
        }
        .padding(.horizontal, 8)
    }

    private func statusCard(_ text: String, systemImage: String, showProgress: Bool) -> some View {
        VStack(spacing: 12) {
            if showProgress {
                ProgressView()
                    .tint(session.supportsHardwareScan ? Color.accentColor : Color.white)
            }
            Label(text, systemImage: systemImage)
                .font(.title3)
                .foregroundStyle(session.supportsHardwareScan ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.white))
                .multilineTextAlignment(.center)
        }
    }

    private func finishedCard(_ result: ScanResult) -> some View {
        let formatter = MeasurementFormatterUtil.shared
        return VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 40))
                .foregroundStyle(.green)
            Text("scan.done")
                .font(.title2.weight(.semibold))
                .foregroundStyle(session.supportsHardwareScan ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.white))
            Text("\(formatter.dimension(result.width)) × \(formatter.dimension(result.height))")
                .font(.title3.monospacedDigit())
                .foregroundStyle(session.supportsHardwareScan ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.white.opacity(0.95)))
            if result.skirting.present, let clearance = result.skirting.clearanceHintMm {
                Text(String(format: String(localized: "scan.finished.skirting"), locale: .current, clearance))
                    .font(.footnote)
                    .foregroundStyle(session.supportsHardwareScan ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.white.opacity(0.75)))
            }
            if result.isMock {
                Text("scan.mock_banner")
                    .font(.caption)
                    .foregroundStyle(session.supportsHardwareScan ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.white.opacity(0.65)))
            }
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch session.phase {
        case .idle, .coaching:
            Button(String(localized: "scan.start")) {
                session.beginCapture()
            }
            .buttonStyle(ScanPrimaryButtonStyle())
        case .markEdges:
            if session.usesMockData {
                Button(String(localized: "common.ok")) {
                    session.confirmMockEdges()
                }
                .buttonStyle(ScanPrimaryButtonStyle())
            }
        case .finished(let result):
            Button(String(localized: "common.done")) {
                store.applyScan(
                    projectId: projectId,
                    roomId: roomId,
                    wallId: wallId,
                    result: result
                )
                dismiss()
            }
            .buttonStyle(ScanPrimaryButtonStyle())
        case .failed:
            Button(String(localized: "scan.retry")) {
                session.retryAfterFailure()
            }
            .buttonStyle(ScanPrimaryButtonStyle())
        case .capturing, .sampleProfile:
            EmptyView()
        }
    }
}

private struct ScanPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(
                Color.accentColor.opacity(configuration.isPressed ? 0.75 : 1),
                in: RoundedRectangle(cornerRadius: 14)
            )
            .foregroundStyle(.white)
    }
}
