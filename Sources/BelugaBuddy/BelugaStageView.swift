import SwiftUI
import AppKit

struct SingleLayerFrameView: NSViewRepresentable {
    let displayLayer: CALayer

    func makeNSView(context: Context) -> SingleLayerHostNSView {
        SingleLayerHostNSView(displayLayer: displayLayer)
    }

    func updateNSView(_ nsView: SingleLayerHostNSView, context: Context) {
        nsView.layoutDisplayLayer()
    }
}

final class SingleLayerHostNSView: NSView {
    private let displayLayer: CALayer

    init(displayLayer: CALayer) {
        self.displayLayer = displayLayer
        super.init(frame: .zero)

        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.isOpaque = false
        layer?.addSublayer(displayLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        layoutDisplayLayer()
    }

    func layoutDisplayLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.frame = bounds
        CATransaction.commit()
    }
}

struct BelugaStageView: View {
    @ObservedObject var engine: BelugaIdleEngine
    @ObservedObject var bubbles: BubbleController
    @Binding var showDebugPill: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate

            // Out-of-phase macro buoyancy swell (irrational period ratios: 11.3s, 17.1s, 19.7s)
            let bobY = sin(t * (2.0 * .pi / 11.3)) * 3.5
            let swayX = cos(t * (2.0 * .pi / 17.1)) * 2.0
            let tiltDeg = sin(t * (2.0 * .pi / 19.7) + 0.9) * 0.85

            ZStack(alignment: .bottom) {
                // Balanced compact framing (minimal top headroom so Beluga drags cleanly up to the menu bar)
                SingleLayerFrameView(displayLayer: engine.displayLayer)
                    .padding(.top, 24)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                    .offset(x: swayX, y: bobY)
                    .rotationEffect(.degrees(tiltDeg))

                WatercolorBubblesOverlay(controller: bubbles, now: t)

                if showDebugPill {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(engine.isCrossfading ? Color.cyan : Color.white.opacity(0.85))
                            .frame(width: 6, height: 6)
                        Text(engine.currentClip.displayName)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.95))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(Color(red: 0.10, green: 0.16, blue: 0.24).opacity(0.76))
                    )
                    .padding(.bottom, 4)
                    .transition(.opacity)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                bubbles.spawnBubbleCluster(count: 2)
            }
            .onChange(of: timeline.date) { _, newDate in
                bubbles.tick(now: newDate.timeIntervalSinceReferenceDate)
            }
        }
        .background(Color.clear)
    }
}
