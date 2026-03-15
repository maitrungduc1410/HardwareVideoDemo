import SwiftUI
import AVFoundation

/// SwiftUI wrapper that hosts an AVSampleBufferDisplayLayer inside the
/// normal window view hierarchy. Screen-capture protection is handled
/// by the layer's `preventsCapture` property (set in VideoPlayerManager),
/// so no separate overlay window is needed.
struct SecureVideoView: NSViewRepresentable {
    let displayLayer: AVSampleBufferDisplayLayer

    func makeNSView(context: Context) -> VideoLayerView {
        VideoLayerView(displayLayer: displayLayer)
    }

    func updateNSView(_ nsView: VideoLayerView, context: Context) {}
}

/// A layer-backed NSView whose sole job is to keep the display layer's
/// frame in sync with the view's bounds on every layout pass.
class VideoLayerView: NSView {
    private let displayLayer: AVSampleBufferDisplayLayer

    init(displayLayer: AVSampleBufferDisplayLayer) {
        self.displayLayer = displayLayer
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(displayLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        // Disable implicit CALayer animations so the layer resizes
        // instantly instead of interpolating to the new frame.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.frame = bounds
        CATransaction.commit()
    }
}
