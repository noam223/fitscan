import SwiftUI
import UIKit

@MainActor
struct RulerFlowView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var session = RulerSession()

    var body: some View {
        NavigationStack {
            Group {
                switch session.phase {
                case .failed(let message):
                    failure(message)
                default:
                    content
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .fieldBackground()
            .navigationTitle("ruler.title")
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
    }

    private var content: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                RulerViewfinder(session: session)
                    .frame(minHeight: geometry.size.height * 0.42, maxHeight: .infinity)
                controls
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: Field.gap) {
            Text(LocalizedStringKey(session.instructionKey))
                .font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            Text("ruler.subtitle")
                .font(Field.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let hint = session.trackingHintText {
                FieldNotice(text: hint, warning: true)
            }

            if session.missedHit {
                FieldNotice(text: String(localized: "ruler.miss"), warning: true)
            }

            if let mm = session.distanceMm {
                VStack(alignment: .leading, spacing: 6) {
                    Text("ruler.distance")
                        .font(Field.caption)
                        .foregroundStyle(.secondary)
                    Text(MeasurementFormatterUtil.shared.formatMm(mm))
                        .font(Field.reading)
                        .foregroundStyle(Field.mint)
                        .accessibilityLabel(Text(MeasurementFormatterUtil.shared.formatMm(mm)))
                    if let meters = session.distanceMeters {
                        Text(String(format: String(localized: "ruler.meters"), locale: .current, Double(meters)))
                            .font(Field.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fieldPanel(dark: true)
            }

            switch session.phase {
            case .ready:
                Button {
                    session.beginMeasuring()
                } label: {
                    Label(session.usesMockData ? "ruler.mock.start" : "ruler.start",
                          systemImage: "ruler")
                }
            case .markFirst, .markSecond:
                Button {
                    session.mark()
                } label: {
                    Label(session.phase == .markFirst ? "ruler.place_a" : "ruler.place_b",
                          systemImage: "plus.viewfinder")
                }
                // Only wait for the camera session — Measure also lets you tap while tracking settles.
                .disabled(!session.canMark)
                HStack(spacing: Field.gap) {
                    if session.pointA != nil {
                        Button("ruler.undo") { session.undo() }
                            .buttonStyle(.plain)
                            .font(Field.caption.weight(.semibold))
                            .foregroundStyle(Field.mint)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    Button("ruler.clear") { session.clear() }
                        .buttonStyle(.plain)
                        .font(Field.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            case .measured:
                Button {
                    session.beginMeasuring()
                } label: {
                    Label("ruler.measure_again", systemImage: "arrow.counterclockwise")
                }
                Button("ruler.undo") { session.undo() }
                    .buttonStyle(.plain)
                    .font(Field.caption.weight(.semibold))
                    .foregroundStyle(Field.mint)
                    .frame(maxWidth: .infinity, minHeight: 44)
            default:
                EmptyView()
            }

            if session.needsCameraAccess {
                Button("scan.settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(.plain)
                .font(Field.caption.weight(.semibold))
                .foregroundStyle(Field.amber)
            }
        }
        .buttonStyle(FieldButtonStyle())
        .padding(Field.inset)
    }

    private func failure(_ message: String) -> some View {
        ContentUnavailableView {
            Label("ruler.failed", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("scan.retry") { session.start() }
                .buttonStyle(.borderedProminent)
        }
    }
}

@MainActor
private struct RulerViewfinder: View {
    let session: RulerSession

    var body: some View {
        ZStack {
            Field.graphite
            if !session.usesMockData {
                ARContainerView(
                    controller: session.arController,
                    showMeshOverlay: session.arController.isRunning
                ) { point in
                    session.mark(at: point)
                }
                .allowsHitTesting(session.phase == .markFirst || session.phase == .markSecond)
            } else {
                mockPlane
            }

            if session.arController.isRunning || session.usesMockData {
                Image(systemName: "scope")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(Color.white)
                    .shadow(color: .black, radius: 1)
                    .allowsHitTesting(false)
            }

            RulerOverlay(session: session)
                .allowsHitTesting(false)
        }
        .clipped()
        .accessibilityHidden(true)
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
            context.fill(Path(wall), with: .color(Field.mint.opacity(0.08)))
            context.stroke(Path(wall), with: .color(.white.opacity(0.7)), lineWidth: 1.5)
        }
        .background(Field.graphite)
        .gesture(
            SpatialTapGesture()
                .onEnded { event in
                    guard session.phase == .markFirst || session.phase == .markSecond else { return }
                    session.mark(at: event.location)
                }
        )
    }
}

/// Projects marked points and the live rubber-band into the camera view.
private struct RulerOverlay: View {
    let session: RulerSession

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { _ in
            Canvas { context, size in
                let project: (SIMD3<Float>) -> CGPoint? = { world in
                    if session.usesMockData {
                        // Match mock worldHit mapping roughly into view space.
                        let x = CGFloat(world.x * 500)
                        let y = CGFloat((1.2 - world.y) * 800)
                        return CGPoint(x: min(size.width - 8, max(8, x)),
                                       y: min(size.height - 8, max(8, y)))
                    }
                    return session.arController.projectToView(world)
                }

                var points: [CGPoint?] = []
                if let a = session.pointA { points.append(project(a)) }
                if let b = session.pointB { points.append(project(b)) }

                let reticle = session.arController.reticlePoint
                    ?? CGPoint(x: size.width / 2, y: size.height / 2)
                let rubber: CGPoint? = (session.phase == .markSecond && session.pointB == nil)
                    ? reticle : nil

                let stroke = StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
                if points.count == 2, let start = points[0], let end = points[1] {
                    var line = Path()
                    line.move(to: start)
                    line.addLine(to: end)
                    context.stroke(line, with: .color(Field.mint.opacity(0.95)), style: stroke)
                } else if let start = points.first ?? nil, let rubber {
                    var band = Path()
                    band.move(to: start)
                    band.addLine(to: rubber)
                    context.stroke(band, with: .color(Field.mint.opacity(0.55)),
                                   style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [8, 6]))
                }

                for (index, point) in points.enumerated() {
                    guard let point else { continue }
                    let dot = CGRect(x: point.x - 7, y: point.y - 7, width: 14, height: 14)
                    context.fill(Path(ellipseIn: dot), with: .color(index == 0 ? Field.mint : Field.amber))
                    context.stroke(Path(ellipseIn: dot.insetBy(dx: -3, dy: -3)),
                                   with: .color(.white.opacity(0.9)), lineWidth: 1.5)
                }
            }
        }
    }
}
