import Foundation
import Darwin
#if canImport(UIKit)
import UIKit
#endif
#if canImport(ARKit)
import ARKit
#endif

enum DeviceInfo {
    static var modelIdentifier: String {
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? "Simulator"
        #elseif canImport(UIKit)
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        let identifier = mirror.children.reduce(into: "") { result, element in
            guard let value = element.value as? Int8, value != 0 else { return }
            result.append(Character(UnicodeScalar(UInt8(value))))
        }
        return identifier.isEmpty ? UIDevice.current.model : identifier
        #else
        return "Unknown"
        #endif
    }

    static var systemVersion: String {
        #if canImport(UIKit)
        UIDevice.current.systemVersion
        #else
        "unknown"
        #endif
    }

    /// LiDAR / scene reconstruction availability. Always false on Simulator.
    static var supportsLiDAR: Bool {
        #if targetEnvironment(simulator)
        return false
        #elseif canImport(ARKit)
        if #available(iOS 13.4, *) {
            return ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
        }
        return false
        #else
        return false
        #endif
    }
}
