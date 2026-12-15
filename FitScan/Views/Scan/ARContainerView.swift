import SwiftUI

#if canImport(ARKit) && canImport(RealityKit)
import ARKit
import RealityKit
import UIKit

struct ARContainerView: UIViewRepresentable {
    var controller: ARScanController
    /// Live LiDAR mesh wireframe so installers see where triangles landed in space.
    var showMeshOverlay: Bool
    var onTap: (CGPoint) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onTap: onTap)
    }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        controller.attach(arView: view)
        Self.applyMeshOverlay(showMeshOverlay, on: view)

        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ uiView: ARView, context: Context) {
        context.coordinator.onTap = onTap
        Self.applyMeshOverlay(showMeshOverlay, on: uiView)
    }

    static func dismantleUIView(_ uiView: ARView, coordinator: Coordinator) {
        uiView.debugOptions.remove(.showSceneUnderstanding)
        uiView.session.pause()
    }

    private static func applyMeshOverlay(_ show: Bool, on view: ARView) {
        if show {
            view.debugOptions.insert(.showSceneUnderstanding)
        } else {
            view.debugOptions.remove(.showSceneUnderstanding)
        }
    }

    final class Coordinator: NSObject {
        var onTap: (CGPoint) -> Void

        init(onTap: @escaping (CGPoint) -> Void) {
            self.onTap = onTap
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            let point = gesture.location(in: view)
            onTap(point)
        }
    }
}
#else
struct ARContainerView: View {
    var controller: ARScanController
    var showMeshOverlay: Bool = false
    var onTap: (CGPoint) -> Void

    var body: some View {
        Color.black
            .overlay {
                Text("scan.no_lidar.message")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .padding()
            }
    }
}
#endif
