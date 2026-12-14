import Foundation

/// Cabinet body planned for a wall. Side closures are scribed to the wall with `clearanceMm` left free.
struct CabinetFit: Codable, Equatable, Hashable {
    static let defaultClearanceMm = 5
    static let defaultDepthMm = 600

    var widthMm: Int
    var depthMm: Int
    /// `nil` means floor to ceiling.
    var heightMm: Int?
    var clearanceMm: Int

    init(widthMm: Int, depthMm: Int = defaultDepthMm, heightMm: Int? = nil,
         clearanceMm: Int = defaultClearanceMm) {
        self.widthMm = widthMm
        self.depthMm = depthMm
        self.heightMm = heightMm
        self.clearanceMm = clearanceMm
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        widthMm = try c.decode(Int.self, forKey: .widthMm)
        depthMm = try c.decodeIfPresent(Int.self, forKey: .depthMm) ?? Self.defaultDepthMm
        heightMm = try c.decodeIfPresent(Int.self, forKey: .heightMm)
        clearanceMm = try c.decodeIfPresent(Int.self, forKey: .clearanceMm) ?? Self.defaultClearanceMm
    }

    /// Body width that leaves room for a closure of `closureMm` plus clearance on each side of `spanMm`.
    static func suggested(forSpanMm spanMm: Double, depthMm: Int?, closureMm: Int = 20,
                          clearanceMm: Int = defaultClearanceMm) -> CabinetFit {
        let raw = spanMm - Double(2 * (closureMm + clearanceMm))
        let width = max(100, Int((raw / 10).rounded(.down)) * 10)
        return CabinetFit(widthMm: width, depthMm: depthMm ?? defaultDepthMm, clearanceMm: clearanceMm)
    }
}
