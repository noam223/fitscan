import Accessibility
import SwiftUI

@MainActor
struct ScanGuide: View {
    let session: ScanSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                progress
                    .layoutPriority(2)
                ScanViewfinder(session: session)
                    .frame(minHeight: geometry.size.height * 0.30, maxHeight: .infinity)
                ViewThatFits(in: .vertical) {
                    controls.fixedSize(horizontal: false, vertical: true)
                    ScrollView { controls }
                        .scrollBounceBehavior(.basedOnSize)
                }
                .layoutPriority(1)
            }
        }
        .onChange(of: instruction) { _, message in
            AccessibilityNotification.Announcement(message).post()
        }
    }

    private var stage: (index: Int, name: String) {
        switch session.phase {
        case .idle, .coaching: (1, String(localized: "scan.step.prepare"))
        case .capturing: (2, String(localized: "scan.step.capture"))
        case .markEdges: (3, String(localized: "scan.step.edges"))
        default: (4, String(localized: "scan.step.profile"))
        }
    }

    private var progress: some View {
        let step = String(format: String(localized: "scan.step"), locale: .current, stage.index)
        return VStack(spacing: Field.gap) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(stage.name).font(.headline)
                    Spacer()
                    Text(step).font(Field.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text(step).font(Field.caption.monospacedDigit())
            }
            HStack(spacing: 5) {
                ForEach(1...4, id: \.self) { index in
                    Rectangle()
                        .fill(index <= stage.index ? Field.mint : Color.white.opacity(0.22))
                        .frame(height: 3)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: stage.index)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, Field.inset)
        .padding(.vertical, Field.gap)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(stage.name))
        .accessibilityValue(Text(step))
    }

    private var instruction: String {
        let demo = session.usesMockData
        switch session.phase {
        case .idle, .coaching:
            return demo ? String(localized: "scan.mock.choose") : String(localized: "scan.coaching")
        case .capturing:
            if demo { return String(localized: "scan.mock.capturing") }
            if !session.arController.isRunning { return String(localized: "scan.camera_start") }
            if let hint = session.arController.trackingHint { return hint }
            if session.missedEdge { return String(localized: "scan.measure_miss") }
            return session.liveWallCorners == nil
                ? String(localized: "scan.capturing")
                : String(localized: "scan.outline_ready")
        case .markEdges:
            if demo { return String(localized: "scan.mock.edge") }
            if let hint = session.arController.trackingHint { return hint }
            if session.missedEdge { return String(localized: "scan.tap_miss") }
            return String(localized: String.LocalizationValue(session.edgeStep.instructionKey))
        default:
            return String(localized: "scan.sample_profile")
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: Field.gap) {
            Text(instruction)
                .font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let tip = surfaceTip {
                Text(tip)
                    .font(Field.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            switch session.phase {
            case .idle, .coaching:
                if session.usesMockData { scenarios }
                Button {
                    session.beginCapture()
                } label: {
                    Label(session.usesMockData ? String(localized: "scan.mock.start") : String(localized: "scan.start"),
                          systemImage: session.usesMockData ? "play.fill" : "viewfinder")
                }
                .disabled(session.phase == .idle)
            case .capturing where !session.usesMockData:
                liveQualityMeter
                meshProgress
                Button {
                    session.measureWall()
                } label: {
                    Label("scan.measure_wall", systemImage: "ruler")
                }
                .disabled(!session.canMarkEdges)
                Button("scan.mark_manually") { session.beginMarking() }
                    .buttonStyle(.plain)
                    .font(Field.caption.weight(.semibold))
                    .foregroundStyle(Field.mint)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .disabled(!session.canMarkEdges)
            case .markEdges:
                if !session.usesMockData { liveQualityMeter }
                edgeControls
            default:
                if !reduceMotion && session.phase == .sampleProfile {
                    ProgressView().tint(Field.mint).accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(FieldButtonStyle())
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Field.inset)
    }

    private var surfaceTip: String? {
        guard !session.usesMockData else { return nil }
        switch session.phase {
        case .idle, .coaching, .capturing:
            return String(localized: "scan.tip.mirrors")
        case .markEdges:
            return session.autoDetectFailed
                ? String(localized: "scan.auto_failed")
                : String(localized: "scan.mark_tip")
        default:
            return nil
        }
    }

    private var scenarios: some View {
        @Bindable var session = session
        return Menu {
            Picker("scan.mock.scenario", selection: $session.mockScenario) {
                ForEach(MockScanScenario.allCases) { scenario in
                    Text(LocalizedStringKey(scenario.localizationKey)).tag(scenario)
                }
            }
        } label: {
            HStack {
                Text(LocalizedStringKey(session.mockScenario.localizationKey))
                    .multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.subheadline)
            }
            .font(.headline)
            .padding(.horizontal)
            .frame(minHeight: 52)
            .background(Field.graphite, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("scan.mock.scenario"))
        .accessibilityValue(Text(LocalizedStringKey(session.mockScenario.localizationKey)))
    }

    private var liveQualityMeter: some View {
        let quality = session.liveQuality
        let label = String(format: String(localized: "scan.quality.percent"), locale: .current, quality.percent)
        let tint: Color = quality.percent >= 75 ? Field.mint : (quality.percent >= 45 ? Field.amber : .orange)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label)
                    .font(.headline.monospacedDigit())
                Spacer()
                Text(quality.percent >= 75
                     ? String(localized: "scan.quality.band.good")
                     : quality.percent >= 45
                        ? String(localized: "scan.quality.band.fair")
                        : String(localized: "scan.quality.band.poor"))
                    .font(Field.caption.weight(.semibold))
                    .foregroundStyle(tint)
            }
            ProgressView(value: Double(quality.percent), total: 100)
                .tint(tint)
                .animation(reduceMotion ? nil : .linear(duration: 0.2), value: quality.percent)
            if let tipKey = quality.tipKey {
                Text(LocalizedStringKey(tipKey))
                    .font(Field.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !quality.causeKeys.isEmpty {
                Text("scan.quality.live_causes")
                    .font(Field.caption.weight(.semibold))
                    .foregroundStyle(tint)
                    .padding(.top, 2)
                ForEach(quality.causeKeys, id: \.self) { key in
                    Label(LocalizedStringKey(key), systemImage: "lightbulb")
                        .font(Field.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var meshProgress: some View {
        let count = session.arController.triangleCount
        let target = session.meshTarget
        let status = count >= target
            ? String(localized: "scan.mesh.ready")
            : String(format: String(localized: "scan.mesh.count"), locale: .current, count, target)
        return VStack(alignment: .leading, spacing: 6) {
            Text(status).font(Field.caption.monospacedDigit()).foregroundStyle(.secondary)
            if !session.usesMockData {
                Text("scan.mesh.overlay_hint")
                    .font(Field.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ProgressView(value: Double(min(count, target)), total: Double(target))
                .tint(Field.mint)
                .animation(reduceMotion ? nil : .linear(duration: 0.2), value: count)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(status))
    }

    private var edgeControls: some View {
        let step = session.edgeStep
        return VStack(alignment: .leading, spacing: Field.gap) {
            Text(String(format: String(localized: "scan.corner.progress"), locale: .current,
                        step.rawValue + 1, EdgeMarkStep.allCases.count))
                .font(Field.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            HStack(spacing: Field.gap) {
                if step != .bottomLeft {
                    Button {
                        session.undoLastCorner()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .frame(width: 52, height: 52)
                            .background(Field.graphite, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("scan.undo_edge")
                }
                Button {
                    session.markEdge()
                } label: {
                    Text(LocalizedStringKey(step.localizationKey))
                }
                .disabled(!session.usesMockData && !session.arController.isTrackingNormal)
            }
        }
    }
}
