import SwiftUI
import UIKit

/// Full-screen Measure-style ruler: center reticle, live tape, bottom + button.
@MainActor
struct RulerFlowView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var session = RulerSession()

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
    }

    private var measureCanvas: some View {
        GeometryReader { geometry in
            ZStack {
                viewfinder
                    .ignoresSafeArea()

                RulerOverlay(session: session)
                    .allowsHitTesting(false)

                // Measure: small center reticle (fills when a surface is locked).
                MeasureReticle(locked: session.liveHit != nil || session.usesMockData)
                    .allowsHitTesting(false)

                VStack(spacing: 0) {
                    topChrome
                    Spacer(minLength: 0)
                    bottomChrome
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, max(12, geometry.safeAreaInsets.bottom > 0 ? 4 : 16))
            }
        }
    }

    /// Prefer live ARKit tracking copy (MeasureWithAR-style) over static step coaching.
    private var coachingText: String {
        if let hint = session.arController.trackingHint, !session.usesMockData {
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

            // Balance the close button so coaching stays centered.
            Color.clear.frame(width: 40, height: 40)
        }
        .padding(.top, 4)
    }

    private var bottomChrome: some View {
        VStack(spacing: 14) {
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
        .ignoresSafeArea()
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

/// Projects points, the live rubber-band, and the mid-line distance label.
private struct RulerOverlay: View {
    let session: RulerSession

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { _ in
            GeometryReader { geometry in
                let size = geometry.size
                let project = projector(in: size)
                let a = session.pointA.flatMap(project)
                let b = session.pointB.flatMap(project)
                let live = liveEndpoint(project: project, size: size)
                let lineEnd = b ?? live
                let showLive = session.pointA != nil && session.pointB == nil && live != nil
                let mm = session.liveDistanceMm

                ZStack {
                    if let a, let lineEnd {
                        Path { path in
                            path.move(to: a)
                            path.addLine(to: lineEnd)
                        }
                        .stroke(
                            Color.white,
                            style: StrokeStyle(
                                lineWidth: showLive ? 2 : 2.5,
                                lineCap: .round,
                                lineJoin: .round
                            )
                        )
                        .shadow(color: .black.opacity(0.35), radius: 1)

                        if let mm {
                            Text(MeasurementFormatterUtil.shared.formatMm(mm))
                                .font(.system(size: 17, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.black)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                                .position(midpoint(a, lineEnd))
                        }
                    }

                    if let a {
                        pointDot(at: a)
                    }
                    if let b {
                        pointDot(at: b)
                    }
                }
                .frame(width: size.width, height: size.height)
            }
        }
        .allowsHitTesting(false)
    }

    private func projector(in size: CGSize) -> (SIMD3<Float>) -> CGPoint? {
        { world in
            if session.usesMockData {
                let x = CGFloat(world.x * 500)
                let y = CGFloat((1.2 - world.y) * 800)
                return CGPoint(
                    x: min(size.width - 8, max(8, x)),
                    y: min(size.height - 8, max(8, y))
                )
            }
            return session.arController.projectToView(world)
        }
    }

    private func liveEndpoint(
        project: (SIMD3<Float>) -> CGPoint?,
        size: CGSize
    ) -> CGPoint? {
        guard session.pointA != nil, session.pointB == nil else { return nil }
        if let live = session.liveHit?.position, let point = project(live) {
            return point
        }
        // Fallback: stretch to the optical center (Measure keeps the tape on the reticle).
        return session.arController.reticlePoint
            ?? CGPoint(x: size.width / 2, y: size.height / 2)
    }

    private func midpoint(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 - 18)
    }

    private func pointDot(at point: CGPoint) -> some View {
        ZStack {
            Circle()
                .fill(.white)
                .frame(width: 12, height: 12)
            Circle()
                .strokeBorder(.black.opacity(0.35), lineWidth: 1)
                .frame(width: 12, height: 12)
        }
        .position(point)
    }
}
