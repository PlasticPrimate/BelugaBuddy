import SwiftUI
import AppKit
import AVFoundation

struct DualPlayerLayerView: NSViewRepresentable {
    let engine: BelugaIdleEngine

    func makeNSView(context: Context) -> DualPlayerHostNSView {
        DualPlayerHostNSView(layerA: engine.layerA, layerB: engine.layerB)
    }

    func updateNSView(_ nsView: DualPlayerHostNSView, context: Context) {
        nsView.layoutPlayerLayers()
    }
}

final class DualPlayerHostNSView: NSView {
    private let layerA: AVPlayerLayer
    private let layerB: AVPlayerLayer

    init(layerA: AVPlayerLayer, layerB: AVPlayerLayer) {
        self.layerA = layerA
        self.layerB = layerB
        super.init(frame: .zero)

        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.isOpaque = false
        layer?.addSublayer(layerA)
        layer?.addSublayer(layerB)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        layoutPlayerLayers()
    }

    func layoutPlayerLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layerA.frame = bounds
        layerB.frame = bounds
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
            // Bridges the 8s clip hand-offs seamlessly so no two hovers ever look identical!
            let bobY = sin(t * (2.0 * .pi / 11.3)) * 3.5
            let swayX = cos(t * (2.0 * .pi / 17.1)) * 2.0
            let tiltDeg = sin(t * (2.0 * .pi / 19.7) + 0.9) * 0.85

            ZStack(alignment: .bottom) {
                // Extra top headroom so bubbles float cleanly above the Beluga without clipping
                DualPlayerLayerView(engine: engine)
                    .padding(.top, 52)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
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
                    .padding(.bottom, 6)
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
