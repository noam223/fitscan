import SwiftUI
import UIKit

/// Full-screen Measure-style ruler: center reticle, live tape, bottom + button.
@MainActor
struct RulerFlowView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var session = RulerSession()
    @State private var showCalibration = false
    @State private var showDiagnostics = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch session.phase {
            case .failed(let message):
                failure(message)
            default:
                measureCanvas
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .onAppear {
            if session.phase == .idle { session.start() }
        }
        .onDisappear { session.cancel() }
        .sheet(isPresented: $showCalibration) {
            RulerCalibrationView(pending: session.makeTrial())
        }
    }

    private var measureCanvas: some View {
        GeometryReader { geometry in
            ZStack {
                viewfinder

                // Same full-bleed space as the AR view so project() maps 1:1 onto the pill.
                RulerDistanceLabel(session: session)
                    .allowsHitTesting(false)

                MeasureReticle(locked: session.liveHitIsFresh || session.usesMockData)
                    .allowsHitTesting(false)

                VStack(spacing: 0) {
                    topChrome
                    if showDiagnostics, !session.usesMockData {
                        HStack {
                            RulerDiagnosticPanel(diagnostic: session.diagnostic)
                            Spacer(minLength: 40)
                        }
                        .padding(.top, 8)
                    }
                    Spacer(minLength: 0)
                    bottomChrome
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, max(12, geometry.safeAreaInsets.bottom > 0 ? 4 : 16))
            }
            .ignoresSafeArea()
        }
    }

    /// A fast move discarded the tape. That note outranks the generic tracking hint.
    private var coachingText: String {
        if session.fastMotionNotice, !session.usesMockData {
            return String(localized: "ruler.too_fast")
        }
        if let hint = session.arController.trackingHint, !session.usesMockData,
           session.arController.rulerPlacementBlocked || !session.liveHitIsFresh {
            return hint
        }
        return String(localized: String.LocalizationValue(session.coachingKey))
    }

    private var viewfinder: some View {
        Group {
            if !session.usesMockData {
                ARContainerView(
                    controller: session.arController,
                    showMeshOverlay: false
                ) { _ in
                    // Measure uses the + button; taps on the feed are ignored.
                }
                .allowsHitTesting(false)
            } else {
                mockPlane
            }
        }
    }

    private var topChrome: some View {
        HStack(alignment: .top) {
            Button {
                session.cancel()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.black.opacity(0.35), in: Circle())
            }
            .accessibilityLabel(Text("scan.cancel"))

            Spacer(minLength: 12)

            Text(coachingText)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.black.opacity(0.4), in: Capsule())
                .frame(maxWidth: 260)

            Spacer(minLength: 12)

            Button {
                showDiagnostics.toggle()
            } label: {
                Image(systemName: "waveform")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.black.opacity(0.35), in: Circle())
            }
            .accessibilityLabel(Text("ruler.diag.toggle"))
        }
        .padding(.top, 4)
    }

    private var bottomChrome: some View {
        VStack(spacing: 14) {
            if session.isComplete {
                Button { showCalibration = true } label: {
                    Text("ruler.save_trial")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.white, in: Capsule())
                }
            }

            if !showDiagnostics, let source = session.liveHit?.source, !session.usesMockData {
                Text(LocalizedStringKey(source.localizationKey))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }

            if session.fastMotionNotice {
                Text("ruler.too_fast")
                    .font(.footnote.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.orange.opacity(0.9), in: Capsule())
                    .transition(.opacity)
            }

            if session.missedHit {
                Text("ruler.miss")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.red.opacity(0.75), in: Capsule())
                    .transition(.opacity)
            }

            if session.needsCameraAccess {
                Button("scan.settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.yellow)
            }

            HStack(alignment: .center, spacing: 28) {
                secondaryControl(
                    title: "ruler.clear",
                    systemImage: "trash",
                    enabled: session.pointA != nil
                ) {
                    session.clear()
                }

                Button {
                    session.placePoint()
                } label: {
                    ZStack {
                        Circle()
                            .strokeBorder(.white, lineWidth: 4)
                            .frame(width: 78, height: 78)
                        Circle()
                            .fill(session.canPlacePoint ? Color.white : Color.white.opacity(0.35))
                            .frame(width: 64, height: 64)
                        Image(systemName: "plus")
                            .font(.system(size: 28, weight: .medium))
                            .foregroundStyle(.black)
                    }
                }
                .disabled(!session.canPlacePoint)
                .accessibilityLabel(Text(session.pointA == nil ? "ruler.place_a" : "ruler.place_b"))

                secondaryControl(
                    title: "ruler.undo",
                    systemImage: "arrow.uturn.backward",
                    enabled: session.pointA != nil
                ) {
                    session.undo()
                }
            }
            .padding(.bottom, 8)
        }
        .animation(.easeOut(duration: 0.15), value: session.missedHit)
        .animation(.easeOut(duration: 0.15), value: session.fastMotionNotice)
    }

    private func secondaryControl(
        title: LocalizedStringKey,
        systemImage: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.35), in: Circle())
                Text(title)
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(.white.opacity(enabled ? 1 : 0.35))
            .frame(width: 72)
        }
        .disabled(!enabled)
        .accessibilityLabel(Text(title))
    }

    private func failure(_ message: String) -> some View {
        ContentUnavailableView {
            Label("ruler.failed", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("scan.retry") { session.start() }
                .buttonStyle(.borderedProminent)
            Button("scan.cancel") {
                session.cancel()
                dismiss()
            }
            .buttonStyle(.bordered)
        }
        .foregroundStyle(.white)
    }

    private var mockPlane: some View {
        Canvas { context, size in
            var grid = Path()
            for x in stride(from: CGFloat.zero, through: size.width, by: 28) {
                grid.move(to: CGPoint(x: x, y: 0))
                grid.addLine(to: CGPoint(x: x, y: size.height))
            }
            for y in stride(from: CGFloat.zero, through: size.height, by: 28) {
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(grid, with: .color(.white.opacity(0.08)), lineWidth: 1)
            let wall = CGRect(x: size.width * 0.18, y: size.height * 0.2,
                              width: size.width * 0.64, height: size.height * 0.55)
            context.fill(Path(wall), with: .color(Color.white.opacity(0.06)))
            context.stroke(Path(wall), with: .color(.white.opacity(0.55)), lineWidth: 1.5)
        }
        .background(Color(white: 0.12))
    }
}

/// Measure’s center aiming dot — solid when a surface is under the reticle.
private struct MeasureReticle: View {
    var locked: Bool

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(.white.opacity(0.95), lineWidth: 2)
                .frame(width: 18, height: 18)
            Circle()
                .fill(locked ? Color.yellow : Color.white.opacity(0.15))
                .frame(width: 8, height: 8)
        }
        .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
    }
}

/// Screen-space distance pill, locked to the visible midpoint of the world tape.
private struct RulerDistanceLabel: View {
    let session: RulerSession

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { _ in
            GeometryReader { geometry in
                let size = geometry.size
                if let mm = session.liveDistanceMm,
                   let mid = labelAnchor(in: size) {
                    Text(MeasurementFormatterUtil.shared.formatMm(mm))
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                        .position(x: mid.x, y: mid.y - 22)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func labelAnchor(in size: CGSize) -> CGPoint? {
        guard let start = session.pointA else { return nil }
        let endWorld: SIMD3<Float>? = session.pointB ?? session.measurementEnd
        guard let endWorld else { return nil }

        if session.usesMockData {
            let a = mockProject(start, in: size)
            let b = mockProject(endWorld, in: size)
            return visibleMidpoint(from: a, to: b, in: size)
        }

        guard let aAR = session.arController.projectToView(start),
              let bAR = session.arController.projectToView(endWorld),
              let arSize = session.arController.viewSize,
              arSize.width > 1, arSize.height > 1
        else { return nil }

        // Map ARView pixels → this overlay (same full-bleed frame, but sizes can differ a frame).
        let a = CGPoint(x: aAR.x / arSize.width * size.width, y: aAR.y / arSize.height * size.height)
        let b = CGPoint(x: bAR.x / arSize.width * size.width, y: bAR.y / arSize.height * size.height)
        return visibleMidpoint(from: a, to: b, in: size)
    }

    private func mockProject(_ world: SIMD3<Float>, in size: CGSize) -> CGPoint {
        CGPoint(
            x: min(size.width - 8, max(8, CGFloat(world.x * 500))),
            y: min(size.height - 8, max(8, CGFloat((1.2 - world.y) * 800)))
        )
    }

    /// Midpoint of the segment clipped to the screen so the pill stays on the visible tape.
    private func visibleMidpoint(from a: CGPoint, to b: CGPoint, in size: CGSize) -> CGPoint? {
        let inset: CGFloat = 28
        let rect = CGRect(
            x: inset,
            y: inset,
            width: max(0, size.width - inset * 2),
            height: max(0, size.height - inset * 2)
        )
        guard let (start, end) = clipSegment(a, b, to: rect) else {
            // Both ends off-screen but segment may still cross — fall back to center.
            return CGPoint(x: size.width / 2, y: size.height / 2)
        }
        return CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
    }

    private func clipSegment(_ a: CGPoint, _ b: CGPoint, to rect: CGRect) -> (CGPoint, CGPoint)? {
        // Liang–Barsky style parametric clip.
        var t0: CGFloat = 0
        var t1: CGFloat = 1
        let dx = b.x - a.x
        let dy = b.y - a.y

        func clip(_ p: CGFloat, _ q: CGFloat) -> Bool {
            if abs(p) < .ulpOfOne {
                return q >= 0
            }
            let r = q / p
            if p < 0 {
                if r > t1 { return false }
                if r > t0 { t0 = r }
            } else {
                if r < t0 { return false }
                if r < t1 { t1 = r }
            }
            return true
        }

        guard clip(-dx, a.x - rect.minX),
              clip(dx, rect.maxX - a.x),
              clip(-dy, a.y - rect.minY),
              clip(dy, rect.maxY - a.y),
              t0 <= t1
        else { return nil }

        return (
            CGPoint(x: a.x + t0 * dx, y: a.y + t0 * dy),
            CGPoint(x: a.x + t1 * dx, y: a.y + t1 * dy)
        )
    }
}

/// Live failure readout. Orange lines are the conditions that move the locked point.
private struct RulerDiagnosticPanel: View {
    var diagnostic: RulerLiveDiagnostic

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("ruler.diag.title")
                .font(.caption2.weight(.semibold))
            Text(LocalizedStringKey(diagnostic.source.localizationKey))
            Text(diagnostic.tracking)
            Text(cameraLine)
            Text(speedLine)
            Text(windowLine)
            if diagnostic.faultKeys.isEmpty {
                Text("ruler.diag.stable")
                    .foregroundStyle(.green)
            } else {
                ForEach(diagnostic.faultKeys, id: \.self) { key in
                    Text(LocalizedStringKey(key))
                        .foregroundStyle(.orange)
                }
            }
        }
        .font(.caption2.monospaced())
        .foregroundStyle(.white)
        .multilineTextAlignment(.leading)
        .padding(10)
        .frame(maxWidth: 280, alignment: .leading)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var cameraLine: String {
        String(format: String(localized: "ruler.diag.camera"), locale: .current, Double(diagnostic.cameraMeters))
    }

    private var speedLine: String {
        String(format: String(localized: "ruler.diag.speed"), locale: .current, Double(diagnostic.speedMetersPerSecond))
    }

    private var windowLine: String {
        let samples = String(format: String(localized: "ruler.diag.samples"), locale: .current, diagnostic.samples)
        let spread = String(format: String(localized: "ruler.diag.spread"), locale: .current, Double(diagnostic.spreadMeters * 1000))
        let jump = String(format: String(localized: "ruler.diag.jump"), locale: .current, Double(diagnostic.jumpMeters * 1000))
        return "\(samples) · \(spread) · \(jump)"
    }
}
