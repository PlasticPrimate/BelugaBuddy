import SwiftUI

struct WatercolorBubble: Identifiable {
    let id = UUID()
    let birthTime: TimeInterval
    let duration: TimeInterval
    let startXFraction: CGFloat
    let startYFraction: CGFloat
    let diameter: CGFloat
    let driftAmplitude: CGFloat
    let driftFrequency: Double
    let driftPhase: Double
    let riseDistanceFraction: CGFloat
}

@MainActor
final class BubbleController: ObservableObject {
    @Published var bubbles: [WatercolorBubble] = []
    private var nextAutoBubbleAt: TimeInterval = Date().timeIntervalSinceReferenceDate + 8.0

    func tick(now: TimeInterval) {
        // Prune completed bubbles
        bubbles.removeAll { now - $0.birthTime > $0.duration }

        // Rare, unhurried organic bubble clusters (~22–48s apart)
        if now >= nextAutoBubbleAt {
            spawnBubbleCluster(at: now, count: Int.random(in: 1...3))
            nextAutoBubbleAt = now + Double.random(in: 22.0...48.0)
        }
    }

    func spawnBubbleCluster(at now: TimeInterval = Date().timeIntervalSinceReferenceDate, count: Int = 2) {
        for i in 0..<count {
            let delay = Double(i) * Double.random(in: 0.25...0.55)
            let bubble = WatercolorBubble(
                birthTime: now + delay,
                duration: Double.random(in: 3.4...4.8),
                // Spawn gently near the left-facing beluga's snout / melon area
                startXFraction: CGFloat.random(in: 0.21...0.28),
                startYFraction: CGFloat.random(in: 0.38...0.44),
                diameter: CGFloat.random(in: 6.5...13.0),
                driftAmplitude: CGFloat.random(in: 4.0...9.0),
                driftFrequency: Double.random(in: 1.6...2.5),
                driftPhase: Double.random(in: 0...(2 * .pi)),
                riseDistanceFraction: CGFloat.random(in: 0.28...0.36)
            )
            bubbles.append(bubble)
        }
    }
}

struct WatercolorBubblesOverlay: View {
    @ObservedObject var controller: BubbleController
    let now: TimeInterval

    var body: some View {
        Canvas { context, size in
            for b in controller.bubbles {
                let age = now - b.birthTime
                guard age >= 0, age <= b.duration else { continue }
                let t = age / b.duration

                // Smooth ease-out rise + gentle fade in & soft dissolve out
                let easedRise = 1.0 - pow(1.0 - t, 1.8)
                let fadeIn = min(1.0, t / 0.14)
                let fadeOut = t > 0.72 ? max(0.0, 1.0 - (t - 0.72) / 0.28) : 1.0
                let opacity = fadeIn * fadeOut * 0.85

                let scale = 0.65 + 0.45 * min(1.0, t * 1.4)
                let d = b.diameter * scale

                let x = size.width * b.startXFraction
                    + sin(age * b.driftFrequency + b.driftPhase) * b.driftAmplitude
                let y = size.height * b.startYFraction
                    - size.height * b.riseDistanceFraction * easedRise

                let rect = CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d)

                // Soft translucent cerulean watercolor fill
                let fillColor = Color(red: 0.76, green: 0.90, blue: 0.96).opacity(0.32 * opacity)
                context.fill(Path(ellipseIn: rect), with: .color(fillColor))

                // Delicate hand-inked charcoal-cerulean rim
                let rimColor = Color(red: 0.18, green: 0.29, blue: 0.38).opacity(0.68 * opacity)
                context.stroke(Path(ellipseIn: rect), with: .color(rimColor), lineWidth: 1.15)

                // Tiny crisp watercolor highlight dot
                let hlSize = max(1.8, d * 0.24)
                let hlRect = CGRect(
                    x: rect.minX + d * 0.22,
                    y: rect.minY + d * 0.20,
                    width: hlSize,
                    height: hlSize
                )
                context.fill(Path(ellipseIn: hlRect), with: .color(Color.white.opacity(0.92 * opacity)))
            }
        }
        .allowsHitTesting(false)
    }
}
