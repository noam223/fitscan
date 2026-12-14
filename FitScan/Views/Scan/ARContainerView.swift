import SwiftUI

#if canImport(ARKit) && canImport(RealityKit)
import ARKit
import RealityKit
import UIKit

struct ARContainerView: UIViewRepresentable {
    var controller: ARScanController
    var onTap: (CGPoint) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onTap: onTap)
    }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero)
        view.automaticallyConfigureSession = false
        controller.attach(arView: view)

        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        view.addGestureRecognizer(tap)
        context.coordinator.arView = view
        return view
    }

    func updateUIView(_ uiView: ARView, context: Context) {
        context.coordinator.onTap = onTap
    }

    static func dismantleUIView(_ uiView: ARView, coordinator: Coordinator) {
        uiView.session.pause()
    }

    final class Coordinator: NSObject {
        var onTap: (CGPoint) -> Void
        weak var arView: ARView?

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
