import AVFoundation
import Foundation
import Observation
import UIKit
import simd

/// A locked tape end. `filtered` is the median used for the distance; `raw` is the last frame.
struct RulerPlacedPoint: Equatable {
    var filtered: SIMD3<Float>
    var raw: SIMD3<Float>
    var source: HitSource
    var cameraDistanceMeters: Float
}

enum RulerPhase: Equatable {
    case idle
    case calibrating
    case measuring
    case failed(String)
}

/// What the ruler is doing this frame, so a bad lock can be seen while aiming.
struct RulerLiveDiagnostic: Equatable {
    var source: HitSource = .unknown
    var tracking: String = "unavailable"
    var cameraMeters: Float = 0
    var speedMetersPerSecond: Float = 0
    var samples: Int = 0
    var spreadMeters: Float = 0
    var jumpMeters: Float = 0
    var mixedSources = false
    var fresh = false
    var trackingBlocked = false
    var movingTooFast = false

    /// Localization keys for the failures that would move the locked point.
    var faultKeys: [String] {
        var keys: [String] = []
        if !fresh { keys.append("ruler.diag.fault.surface") }
        if movingTooFast { keys.append("ruler.diag.fault.fast") }
        if trackingBlocked { keys.append("ruler.diag.fault.tracking") }
        switch source {
        case .sceneDepth, .smoothedSceneDepth:
            keys.append("ruler.diag.fault.depth")
        case .estimatedPlane:
            keys.append("ruler.diag.fault.estimated")
        default:
            break
        }
        if mixedSources { keys.append("ruler.diag.fault.mixed") }
        if jumpMeters > 0.015 { keys.append("ruler.diag.fault.jump") }
        if spreadMeters > 0.02 { keys.append("ruler.diag.fault.spread") }
        if fresh, samples < 3, !movingTooFast { keys.append("ruler.diag.fault.hold") }
        return keys
    }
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
    /// Median-locked ends of the current tape. The reticle does not write these.
    private(set) var placedA: RulerPlacedPoint?
    private(set) var placedB: RulerPlacedPoint?
    private(set) var cameraSpeedMetersPerSecond: Float = 0
    /// Live readout for the on-screen diagnostic. Updated every tracking frame.
    private(set) var diagnostic = RulerLiveDiagnostic()

    let usesMockData = !DeviceInfo.supportsLiDAR
    let arController = ARScanController()

    private var mockSeed: Float = 0
    /// Surface of point A — later same-face hits within ~2 cm micro-snap onto it.
    @ObservationIgnored private var firstPlane: RulerGeometry.Plane?
    @ObservationIgnored private var lastFreshHitAt: Date?
    /// How long the last hit keeps the reticle "locked" after depth drops out.
    private static let hitGraceSeconds: TimeInterval = 0.5
    @ObservationIgnored private var lastCameraSample: (position: SIMD3<Float>, time: Date)?
    @ObservationIgnored private var fastMotionNoticeUntil: Date?
    /// Unsmoothed hits under the reticle. Placement medians these; the reticle does not.
    @ObservationIgnored private var rawSamples: [SurfaceHit] = []
    @ObservationIgnored private var jumpPeakMeters: Float = 0
    @ObservationIgnored private var jumpPeakUntil = Date.distantPast
    private static let rawSampleLimit = 8
    private static let minimumLockSamples = 3
    /// Metres of aim change that starts a new sample window. Below this, noise stays in the median.
    private static let reaimMeters: Float = 0.12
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

    /// Live tape length while placing the second point. Uses the raw hit, not the smoothed reticle.
    var liveDistanceMm: Int? {
        if let distanceMm { return distanceMm }
        guard let pointA, let end = measurementEnd else { return nil }
        return RulerGeometry.distanceMm(from: pointA, to: end)
    }

    /// Endpoint the distance label and the tape follow. This is the same median `+` locks,
    /// so a single jumped frame does not move the number.
    var measurementEnd: SIMD3<Float>? {
        if let pointB { return pointB }
        if rawSamples.count >= Self.minimumLockSamples,
           let stable = RulerGeometry.robustPosition(rawSamples.map(\.position)) {
            return stable
        }
        return rawSamples.last?.position ?? liveHit?.position
    }

    var needsCameraAccess: Bool {
        !usesMockData && AVCaptureDevice.authorizationStatus(for: .video) == .denied
    }

    /// A fresh depth hit is enough. White walls often lack visual features; only motion
    /// or missing tracking blocks placement.
    var canPlacePoint: Bool {
        if usesMockData { return phase == .measuring }
        return phase == .measuring
            && arController.isRunning
            && !arController.cameraMovedTooFast
            && trackingAllowsLock
            && rawSamples.count >= Self.minimumLockSamples
            && liveHitIsFresh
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
            if !usesMockData, !surfaceReady || !liveHitIsFresh { return "ruler.find_surface" }
            if !usesMockData, rawSamples.count < Self.minimumLockSamples { return "ruler.hold_still" }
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

        if usesMockData {
            phase = .measuring
            surfaceReady = true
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
                noteFastCameraMotion()
                refreshLiveCursor()
                syncWorldOverlay()
            }
            try? await Task.sleep(for: .milliseconds(33))
        }
    }

    /// A fast move while a tape is in progress shifts the mesh, so the points are dropped
    /// and the user starts again from the first point.
    private func noteFastCameraMotion() {
        let noticeStillVisible = fastMotionNoticeUntil.map { Date() < $0 } ?? false
        fastMotionNotice = noticeStillVisible

        guard !usesMockData else { return }
        let tooFast = arController.cameraMovedTooFast || cameraSpeedIsTooFast()
        guard tooFast, pointA != nil else { return }

        fastMotionNoticeUntil = Date().addingTimeInterval(6)
        fastMotionNotice = true
        resetMeasurementState()
    }

    private func cameraSpeedIsTooFast() -> Bool {
        guard let position = arController.cameraWorldPosition else { return false }
        let now = Date()
        defer { lastCameraSample = (position, now) }
        guard let last = lastCameraSample else { return false }
        let dt = Float(now.timeIntervalSince(last.time))
        let moved = simd_distance(position, last.position)
        if dt > 0.02 && dt < 0.5 {
            cameraSpeedMetersPerSecond = moved / dt
        }
        return RulerGeometry.cameraMovedTooFast(distanceMeters: moved, dtSeconds: dt)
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
            publishDiagnostic(source: liveHit?.source ?? .unknown, jumpMeters: 0, fresh: liveHitIsFresh)
            return
        }

        let snapped = snappedToFirstSurface(raw)
        let jump = rawSamples.last.map { simd_distance($0.position, snapped.position) } ?? 0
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
        publishDiagnostic(source: snapped.source, jumpMeters: jump, fresh: true)
    }

    /// Numbers the diagnostic panel reads. A jump stays visible for a moment so it can be read.
    private func publishDiagnostic(source: HitSource, jumpMeters: Float, fresh: Bool) {
        let now = Date()
        if jumpMeters > 0.008 {
            jumpPeakMeters = max(jumpMeters, now < jumpPeakUntil ? jumpPeakMeters : 0)
            jumpPeakUntil = now.addingTimeInterval(1.2)
        } else if now > jumpPeakUntil {
            jumpPeakMeters = 0
        }

        let positions = rawSamples.map(\.position)
        let spread: Float
        if let median = RulerGeometry.robustPosition(positions), !positions.isEmpty {
            spread = positions.map { simd_distance($0, median) }.max() ?? 0
        } else {
            spread = 0
        }
        let cameraDistance = arController.cameraWorldPosition.flatMap { camera in
            (liveHit ?? rawSamples.last).map { simd_distance(camera, $0.position) }
        } ?? 0

        diagnostic = RulerLiveDiagnostic(
            source: source,
            tracking: arController.trackingStateLabel,
            cameraMeters: cameraDistance,
            speedMetersPerSecond: cameraSpeedMetersPerSecond,
            samples: rawSamples.count,
            spreadMeters: spread,
            jumpMeters: jumpPeakMeters,
            mixedSources: Set(rawSamples.map(\.source)).count > 1,
            fresh: fresh,
            trackingBlocked: arController.rulerPlacementBlocked,
            movingTooFast: arController.cameraMovedTooFast || cameraSpeedMetersPerSecond > RulerGeometry.maxCameraSpeedMetersPerSecond
        )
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
            live: liveHit,
            showLivePreview: pointA != nil && pointB == nil
        )
    }

    /// Places the candidate the preview just showed (no separate precision raycast).
    func placePoint(at viewPoint: CGPoint? = nil) {
        guard phase == .measuring else { return }
        if !usesMockData, arController.rulerPlacementBlocked {
            missedHit = true
            return
        }

        let hit: SurfaceHit?
        let rawPosition: SIMD3<Float>?
        if usesMockData {
            mockSeed += 1
            let x = (viewPoint.map { Float($0.x) } ?? mockSeed * 180) / 500
            let y = (viewPoint.map { Float($0.y) } ?? 200) / 800
            hit = SurfaceHit(position: SIMD3(x, 1.2 - y, -2.0), normal: SIMD3(0, 0, 1), hasPlane: true, source: .mesh)
            rawPosition = hit?.position
        } else if !trackingAllowsLock || arController.cameraMovedTooFast {
            missedHit = true
            return
        } else if let locked = lockedHit() {
            hit = locked.locked
            rawPosition = locked.raw.position
        } else {
            hit = nil
            rawPosition = nil
        }

        guard let hit, let rawPosition else {
            missedHit = true
            return
        }
        missedHit = false
        fastMotionNotice = false
        fastMotionNoticeUntil = nil
        surfaceReady = true

        let cameraDistance = arController.cameraWorldPosition.map { simd_distance($0, hit.position) } ?? 0
        let placed = RulerPlacedPoint(
            filtered: hit.position,
            raw: rawPosition,
            source: hit.source,
            cameraDistanceMeters: cameraDistance
        )

        if pointA == nil || pointB != nil {
            pointA = hit.position
            pointB = nil
            placedA = placed
            placedB = nil
            firstPlane = RulerGeometry.Plane(position: hit.position, normal: hit.normal)
            rawSamples.removeAll()
        } else {
            pointB = hit.position
            placedB = placed
        }

        liveHit = hit
        syncWorldOverlay()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func undo() {
        missedHit = false
        if pointB != nil {
            pointB = nil
            placedB = nil
        } else if pointA != nil {
            pointA = nil
            placedA = nil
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
        resetMeasurementState()
    }

    private func resetMeasurementState() {
        pointA = nil
        pointB = nil
        liveHit = nil
        liveHitIsFresh = false
        lastFreshHitAt = nil
        lastCameraSample = nil
        missedHit = false
        surfaceReady = usesMockData
        mockSeed = 0
        firstPlane = nil
        placedA = nil
        placedB = nil
        rawSamples.removeAll()
        jumpPeakMeters = 0
        jumpPeakUntil = .distantPast
        diagnostic = RulerLiveDiagnostic()
    }

    /// The current tape as a calibration trial, before a reference distance is entered.
    func makeTrial() -> RulerTrial? {
        guard let placedA, let placedB else { return nil }
        return RulerTrial(
            id: UUID(),
            createdAt: Date(),
            pointA: RulerTrialPoint(
                position: placedA.filtered, hitSource: placedA.source,
                cameraDistanceMeters: placedA.cameraDistanceMeters
            ),
            pointB: RulerTrialPoint(
                position: placedB.filtered, hitSource: placedB.source,
                cameraDistanceMeters: placedB.cameraDistanceMeters
            ),
            rawMeters: simd_distance(placedA.raw, placedB.raw),
            filteredMeters: simd_distance(placedA.filtered, placedB.filtered),
            referenceMeters: nil,
            trackingState: arController.trackingStateLabel,
            cameraSpeedMetersPerSecond: cameraSpeedMetersPerSecond
        )
    }

    /// Median of the recent raw hits. Returns nil until the aim has been steady for a few frames.
    private func lockedHit() -> (locked: SurfaceHit, raw: SurfaceHit)? {
        guard rawSamples.count >= Self.minimumLockSamples,
              let position = RulerGeometry.robustPosition(rawSamples.map(\.position)),
              let raw = rawSamples.last
        else { return nil }
        let nearest = rawSamples.min {
            simd_distance($0.position, position) < simd_distance($1.position, position)
        }
        let hit = SurfaceHit(
            position: position,
            normal: nearest?.normal ?? raw.normal,
            hasPlane: nearest?.hasPlane ?? raw.hasPlane,
            source: RulerGeometry.majoritySource(rawSamples)
        )
        return (snappedToFirstSurface(hit), raw)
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
