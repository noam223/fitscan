import AVFoundation
import Foundation
import Observation
import UIKit
import simd

enum RulerPhase: Equatable {
    case idle
    case calibrating
    case measuring
    case failed(String)
}

/// Two-point ruler on LiDAR depth under the reticle: smooth cursor, place the previewed
/// candidate, micro-snap onto point A's surface (~2 cm) when B is on the same face.
@Observable
@MainActor
final class RulerSession {
    private(set) var phase: RulerPhase = .idle
    private(set) var pointA: SIMD3<Float>?
    private(set) var pointB: SIMD3<Float>?
    /// Live hit under the center reticle (smoothed). Held through short misses so the tape
    /// doesn't vanish while turning; `liveHitIsFresh` says whether it's current.
    private(set) var liveHit: SurfaceHit?
    private(set) var liveHitIsFresh = false
    private(set) var missedHit = false
    private(set) var surfaceReady = false
    /// Shown after a fast move discarded the current tape.
    private(set) var fastMotionNotice = false
    /// The first point stays locked until the phone has swept a little of the room.
    private(set) var spaceMapped = false

    let usesMockData = !DeviceInfo.supportsLiDAR
    let arController = ARScanController()

    private var mockSeed: Float = 0
    /// Surface of point A — later same-face hits within ~2 cm micro-snap onto it.
    @ObservationIgnored private var firstPlane: RulerGeometry.Plane?
    @ObservationIgnored private var lastFreshHitAt: Date?
    /// How long the last hit keeps the reticle "locked" after depth drops out.
    private static let hitGraceSeconds: TimeInterval = 0.5
    @ObservationIgnored private var fastMotionNoticeUntil: Date?
    /// Unsmoothed hits under the reticle. Placement medians these; the reticle does not.
    @ObservationIgnored private var rawSamples: [SurfaceHit] = []
    private static let rawSampleLimit = 8
    private static let minimumLockSamples = 3
    /// Metres of aim change that starts a new sample window. Below this, noise stays in the median.
    private static let reaimMeters: Float = 0.12
    /// Shorter than this, the tape is still sitting on point A and must not be shown.
    private static let minimumTapeMeters: Float = 0.02
    /// Camera travel, in metres, required before the first point can be placed.
    private static let minimumScanPathMeters: Float = 0.8
    /// Mesh below this, with no detected plane, is not yet a surface worth measuring.
    private static let minimumScanTriangles = 400
    @ObservationIgnored private var scanCameraSample: (position: SIMD3<Float>, time: Date)?
    @ObservationIgnored private var cameraPathMeters: Float = 0
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let world = RulerWorldRenderer()

    var distanceMeters: Float? {
        guard let pointA, let pointB else { return nil }
        return simd_distance(pointA, pointB)
    }

    /// Final distance once both points are placed.
    var distanceMm: Int? {
        guard let pointA, let pointB else { return nil }
        return RulerGeometry.distanceMm(from: pointA, to: pointB)
    }

    /// Live tape length while placing the second point. Hidden until the aim has left point A,
    /// so placing the first point does not flash a few millimetres.
    var liveDistanceMm: Int? {
        if let distanceMm { return distanceMm }
        guard let pointA, let end = measurementEnd else { return nil }
        let meters = simd_distance(pointA, end)
        guard meters >= Self.minimumTapeMeters else { return nil }
        return RulerGeometry.distanceMm(from: pointA, to: end)
    }

    /// Where the tape is heading. The latest raw aim, not the point just locked as A.
    var measurementEnd: SIMD3<Float>? {
        if let pointB { return pointB }
        return rawSamples.last?.position
    }

    var needsCameraAccess: Bool {
        !usesMockData && AVCaptureDevice.authorizationStatus(for: .video) == .denied
    }

    /// A fresh surface hit is enough. Moving from A to B must not disable the button.
    var canPlacePoint: Bool {
        if usesMockData { return phase == .measuring }
        return phase == .measuring
            && arController.isRunning
            && !arController.rulerPlacementBlocked
            && trackingAllowsLock
            && liveHitIsFresh
            && (liveHit != nil || !rawSamples.isEmpty)
            && (pointA != nil || spaceMapped)
    }

    /// Normal tracking, or a LiDAR mesh/plane hit on a feature-poor white wall.
    private var trackingAllowsLock: Bool {
        if arController.isTrackingNormal { return true }
        switch rawSamples.last?.source {
        case .mesh, .planeGeometry:
            return !arController.rulerPlacementBlocked
        default:
            return false
        }
    }

    var isComplete: Bool { pointA != nil && pointB != nil }

    var coachingKey: String {
        switch phase {
        case .idle:
            return usesMockData ? "ruler.mock.coaching" : "ruler.coaching"
        case .calibrating:
            return "ruler.calibrating"
        case .measuring:
            if fastMotionNotice { return "ruler.too_fast" }
            if pointA == nil, !spaceMapped { return "ruler.sweep_room" }
            if !usesMockData, !surfaceReady || !liveHitIsFresh { return "ruler.find_surface" }
            if pointA == nil { return "ruler.mark_a" }
            if pointB == nil { return "ruler.mark_b" }
            return "ruler.measured"
        case .failed:
            return "ruler.failed"
        }
    }

    func start() {
        cancel()
        phase = .calibrating
        beginSession()
    }

    private func beginSession() {
        work?.cancel()
        resetMeasurementState()

        resetScanProgress()
        if usesMockData {
            phase = .measuring
            surfaceReady = true
            spaceMapped = true
            return
        }

        phase = .calibrating
        work = Task {
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled else { return }
            guard allowed else {
                fail(String(localized: "scan.error.permission"))
                return
            }
            for _ in 0..<30 {
                guard !Task.isCancelled else { return }
                if arController.hasAttachedView { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !Task.isCancelled else { return }
            arController.start { [weak self] message in self?.fail(message) }
            attachWorldOverlay()
            await monitor()
        }
    }

    private func attachWorldOverlay() {
#if canImport(ARKit) && canImport(RealityKit)
        if let view = arController.attachedARView {
            world.attach(to: view)
        }
#endif
    }

    private func monitor() async {
        while !Task.isCancelled && (arController.isRunning || phase == .calibrating) {
            arController.refreshMeshStats()
            if arController.isRunning {
                if phase == .calibrating {
                    phase = .measuring
                }
                attachWorldOverlay()
                refreshLiveCursor()
                noteScanProgress()
                syncWorldOverlay()
            }
            try? await Task.sleep(for: .milliseconds(33))
        }
    }

    private func refreshLiveCursor() {
        if usesMockData {
            liveHit = SurfaceHit(position: SIMD3(0, 1, -2), normal: SIMD3(0, 0, 1), hasPlane: true, source: .mesh)
            liveHitIsFresh = true
            surfaceReady = true
            return
        }

        guard let raw = arController.raycastSurfaceHit(at: nil) else {
            let withinGrace = lastFreshHitAt.map { Date().timeIntervalSince($0) < Self.hitGraceSeconds } ?? false
            liveHitIsFresh = withinGrace && liveHit != nil
            if pointA == nil, !withinGrace { liveHit = nil }
            return
        }

        let snapped = snappedToFirstSurface(raw)
        // A few centimetres is LiDAR noise. Only a real re-aim throws the window away.
        if let last = rawSamples.last, simd_distance(last.position, snapped.position) > Self.reaimMeters {
            rawSamples.removeAll()
        }
        rawSamples.append(snapped)
        if rawSamples.count > Self.rawSampleLimit {
            rawSamples.removeFirst(rawSamples.count - Self.rawSampleLimit)
        }

        if rawSamples.count >= Self.minimumLockSamples,
           let stable = RulerGeometry.robustPosition(rawSamples.map(\.position)) {
            liveHit = SurfaceHit(
                position: stable,
                normal: snapped.normal,
                hasPlane: snapped.hasPlane,
                source: RulerGeometry.majoritySource(rawSamples)
            )
        } else {
            liveHit = RulerGeometry.smooth(
                previous: liveHit,
                next: snapped,
                factor: 0.35,
                snapThreshold: 0.2
            )
        }
        liveHitIsFresh = true
        lastFreshHitAt = Date()
        surfaceReady = true
    }

    /// Same-face micro-snap onto point A's surface while placing B.
    private func snappedToFirstSurface(_ hit: SurfaceHit) -> SurfaceHit {
        guard let plane = firstPlane, pointA != nil, pointB == nil,
              RulerGeometry.isSameSurface(hitNormal: hit.normal, plane: plane)
        else { return hit }
        let snapped = RulerGeometry.snapToPlane(hit.position, plane: plane)
        guard snapped != hit.position else { return hit }
        return SurfaceHit(position: snapped, normal: plane.normal, hasPlane: hit.hasPlane, source: hit.source)
    }

    private func syncWorldOverlay() {
        world.update(
            pointA: pointA,
            pointB: pointB,
            live: previewHit,
            showLivePreview: showsLiveTape
        )
    }

    /// The tape draws to the current aim. It stays hidden while that aim is still on point A.
    private var previewHit: SurfaceHit? {
        guard var hit = liveHit ?? rawSamples.last else { return nil }
        if pointB == nil, let end = measurementEnd {
            hit = SurfaceHit(position: end, normal: hit.normal, hasPlane: hit.hasPlane, source: hit.source)
        }
        return hit
    }

    private var showsLiveTape: Bool {
        guard pointA != nil, pointB == nil, let end = measurementEnd, let pointA else { return false }
        return simd_distance(pointA, end) >= Self.minimumTapeMeters
    }

    /// Adds camera travel from this session. The first point stays unavailable until the
    /// phone has moved through the room and LiDAR has a surface.
    private func noteScanProgress() {
        guard !spaceMapped, let position = arController.cameraWorldPosition else { return }
        let now = Date()
        defer { scanCameraSample = (position, now) }
        if let last = scanCameraSample {
            let dt = Float(now.timeIntervalSince(last.time))
            let moved = simd_distance(position, last.position)
            if dt > 0.02, dt < 0.5, moved > 0.004, moved < 0.4 {
                cameraPathMeters += moved
            }
        }
        let hasSurface = arController.triangleCount >= Self.minimumScanTriangles
            || liveHit?.source == .planeGeometry
            || rawSamples.contains { $0.source == .planeGeometry }
        if cameraPathMeters >= Self.minimumScanPathMeters, hasSurface {
            spaceMapped = true
        }
    }

    private func resetScanProgress() {
        spaceMapped = false
        cameraPathMeters = 0
        scanCameraSample = nil
    }

    /// Places the candidate the preview just showed (no separate precision raycast).
    func placePoint(at viewPoint: CGPoint? = nil) {
        guard phase == .measuring else { return }
        if pointA == nil, !spaceMapped, !usesMockData { return }
        if !usesMockData, arController.rulerPlacementBlocked {
            missedHit = true
            return
        }

        let hit: SurfaceHit?
        if usesMockData {
            mockSeed += 1
            let x = (viewPoint.map { Float($0.x) } ?? mockSeed * 180) / 500
            let y = (viewPoint.map { Float($0.y) } ?? 200) / 800
            hit = SurfaceHit(position: SIMD3(x, 1.2 - y, -2.0), normal: SIMD3(0, 0, 1), hasPlane: true, source: .mesh)
        } else if !trackingAllowsLock {
            missedHit = true
            return
        } else {
            hit = lockedHit() ?? rawSamples.last ?? liveHit
        }

        guard let hit else {
            missedHit = true
            return
        }
        missedHit = false
        fastMotionNotice = false
        fastMotionNoticeUntil = nil
        surfaceReady = true

        if pointA == nil || pointB != nil {
            pointA = hit.position
            pointB = nil
            firstPlane = RulerGeometry.Plane(position: hit.position, normal: hit.normal)
            rawSamples.removeAll()
        } else {
            pointB = hit.position
        }

        liveHit = hit
        syncWorldOverlay()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func undo() {
        missedHit = false
        if pointB != nil {
            pointB = nil
        } else if pointA != nil {
            pointA = nil
            firstPlane = nil
            liveHit = nil
        }
        syncWorldOverlay()
    }

    func clear() {
        fastMotionNotice = false
        fastMotionNoticeUntil = nil
        resetMeasurementState()
        syncWorldOverlay()
    }

    func cancel() {
        work?.cancel()
        work = nil
        world.clear()
        arController.stop()
        phase = .idle
        fastMotionNotice = false
        fastMotionNoticeUntil = nil
        resetScanProgress()
        resetMeasurementState()
    }

    private func resetMeasurementState() {
        pointA = nil
        pointB = nil
        liveHit = nil
        liveHitIsFresh = false
        lastFreshHitAt = nil
        missedHit = false
        surfaceReady = usesMockData
        mockSeed = 0
        firstPlane = nil
        rawSamples.removeAll()
    }

    /// Median when the recent aim held still. Otherwise the latest hit, so a moving
    /// reticle can still place point B where it is aimed.
    private func lockedHit() -> SurfaceHit? {
        guard let raw = rawSamples.last else { return nil }
        guard rawSamples.count >= Self.minimumLockSamples,
              let position = RulerGeometry.robustPosition(rawSamples.map(\.position))
        else { return snappedToFirstSurface(raw) }
        let spread = rawSamples.map { simd_distance($0.position, position) }.max() ?? 0
        guard spread < 0.04 else { return snappedToFirstSurface(raw) }
        let nearest = rawSamples.min {
            simd_distance($0.position, position) < simd_distance($1.position, position)
        }
        let hit = SurfaceHit(
            position: position,
            normal: nearest?.normal ?? raw.normal,
            hasPlane: nearest?.hasPlane ?? raw.hasPlane,
            source: RulerGeometry.majoritySource(rawSamples)
        )
        return snappedToFirstSurface(hit)
    }

    private func fail(_ message: String) {
        work?.cancel()
        work = nil
        world.clear()
        arController.stop()
        phase = .failed(message)
        fastMotionNotice = false
        fastMotionNoticeUntil = nil
        resetMeasurementState()
    }
}
