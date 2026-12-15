import SwiftUI

@MainActor
struct ScanViewfinder: View {
    let session: ScanSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Field.graphite
            if !session.usesMockData {
                ARContainerView(
                    controller: session.arController,
                    showMeshOverlay: showsLiveMesh
                ) { point in
                    session.markEdge(at: point)
                }
                .allowsHitTesting(session.phase == .markEdges)
                if session.arController.isRunning {
                    Image(systemName: "scope")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(Color.white)
                        .shadow(color: .black, radius: 1)
                        .allowsHitTesting(false)
                }
            }
            if session.usesMockData || !session.arController.isRunning {
                WallDrawing(
                    scenario: session.usesMockData ? session.mockScenario : .fullWallStraight,
                    marking: session.phase == .markEdges ? session.edgeStep : nil,
                    showMesh: session.phase != .idle && session.phase != .coaching
                )
                .background(Field.graphite)
                if !reduceMotion && session.usesMockData && session.phase == .capturing {
                    DemoSweep()
                }
            }
            ViewfinderCorners()
                .stroke(Field.mint, lineWidth: 2)
                .shadow(color: .black.opacity(0.6), radius: 1)
                .padding(Field.inset)
                .allowsHitTesting(false)
        }
        .clipped()
        .accessibilityHidden(true)
    }

    /// Show reconstructed triangles while capturing and marking edges.
    private var showsLiveMesh: Bool {
        switch session.phase {
        case .capturing, .markEdges, .sampleProfile:
            return true
        default:
            return false
        }
    }
}

private struct DemoSweep: View {
    @State private var swept = false

    var body: some View {
        GeometryReader { geometry in
            Rectangle()
                .fill(Field.mint)
                .frame(height: 2)
                .padding(.horizontal, Field.inset)
                .offset(y: geometry.size.height * (swept ? 0.86 : 0.14))
                .onAppear {
                    withAnimation(.easeInOut(duration: 0.9)) { swept = true }
                }
        }
    }
}

private struct ViewfinderCorners: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let side = min(24, min(rect.width, rect.height) / 5)
        for x in [rect.minX, rect.maxX] {
            for y in [rect.minY, rect.maxY] {
                path.move(to: CGPoint(x: x, y: y + (y == rect.minY ? side : -side)))
                path.addLine(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x + (x == rect.minX ? side : -side), y: y))
            }
        }
        return path
    }
}

/// Schematic, never a live overlay. The physical left/right edges don't flip in Hebrew.
private struct WallDrawing: View {
    let scenario: MockScanScenario
    let marking: EdgeMarkStep?
    let showMesh: Bool

    var body: some View {
        Canvas { context, size in
            let inset: CGFloat = scenario == .fullWallStraight ? 0.17 : 0.25
            let wall = CGRect(origin: .zero, size: size)
                .insetBy(dx: size.width * inset, dy: size.height * 0.20)
            let depth = scenario == .nicheWithSkirting ? size.width * 0.11 : 0
            let bow = scenario == .bowedWall ? wall.height * 0.10 : 0

            // Elevation grid and receding jambs.
            var grid = Path()
            for x in stride(from: size.width / 2, through: size.width, by: 24) {
                for column in [x, size.width - x] {
                    grid.move(to: CGPoint(x: column, y: 0))
                    grid.addLine(to: CGPoint(x: column, y: size.height))
                }
            }
            for y in stride(from: CGFloat.zero, through: size.height, by: 24) {
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(grid, with: .color(.white.opacity(0.07)), lineWidth: 1)

            var surround = Path()
            if depth > 0 {
                surround.addRect(wall.insetBy(dx: -depth, dy: -depth * 0.4))
                for x in [wall.minX, wall.maxX] {
                    for y in [wall.minY, wall.maxY] {
                        surround.move(to: CGPoint(x: x, y: y))
                        surround.addLine(to: CGPoint(
                            x: x + (x < wall.midX ? -depth : depth),
                            y: y + (y < wall.midY ? -depth : depth) * 0.4
                        ))
                    }
                }
                context.stroke(surround, with: .color(.white.opacity(0.5)), lineWidth: 1)
            }

            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: wall.minX + x * wall.width,
                        y: wall.minY + y * wall.height + bow * sin(x * .pi))
            }

            var face = Path()
            for i in 0...16 {
                let x = CGFloat(i) / 16
                if i == 0 { face.move(to: point(x, 0)) }
                else { face.addLine(to: point(x, 0)) }
            }
            for i in (0...16).reversed() { face.addLine(to: point(CGFloat(i) / 16, 1)) }
            face.closeSubpath()
            context.fill(face, with: .color(Field.mint.opacity(0.08)))
            context.stroke(face, with: .color(.white.opacity(0.9)), lineWidth: 1.5)

            var mesh = Path()
            for row in 0..<8 {
                for column in 0..<8 {
                    let x = CGFloat(column) / 8
                    let y = CGFloat(row) / 8
                    mesh.move(to: point(x, y))
                    mesh.addLine(to: point(x + 0.125, y))
                    mesh.addLine(to: point(x, y + 0.125))
                    mesh.addLine(to: point(x, y))
                }
            }
            context.stroke(mesh, with: .color(Field.mint.opacity(showMesh ? 0.55 : 0.12)), lineWidth: 1)
            if scenario != .fullWallStraight {
                var skirting = Path()
                skirting.move(to: point(0, 0.93))
                for i in 1...16 { skirting.addLine(to: point(CGFloat(i) / 16, 0.93)) }
                context.stroke(skirting, with: .color(.white.opacity(0.8)), lineWidth: 2)
            }

            if let marking {
                let edge = marking == .needLeft ? wall.minX : wall.maxX
                var guide = Path()
                guide.move(to: CGPoint(x: edge, y: wall.minY))
                guide.addLine(to: CGPoint(x: edge, y: wall.maxY))
                context.stroke(guide, with: .color(Field.mint), lineWidth: 4)
                let marker = CGRect(x: edge - 10, y: wall.midY - 10, width: 20, height: 20)
                context.fill(Path(ellipseIn: marker), with: .color(Field.graphite))
                context.stroke(Path(ellipseIn: marker), with: .color(Field.mint), lineWidth: 3)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}
