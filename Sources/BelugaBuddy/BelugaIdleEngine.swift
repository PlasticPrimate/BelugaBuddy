import Foundation
import AVFoundation
import QuartzCore
import Combine

enum BelugaIdleClip: String, CaseIterable, Identifiable {
    case floatA       = "idle_float_a"
    case dipBlink     = "idle_dip_blink"
    case driftDouble  = "idle_drift_double"
    case tiltBlink    = "idle_tilt_blink"
    case tailSwish    = "idle_tail_swish"
    case eyesClosed   = "idle_eyes_closed"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .floatA:      return "Float (Calm)"
        case .dipBlink:    return "Dip + Blink"
        case .driftDouble: return "Drift + Double Blink"
        case .tiltBlink:   return "Head Tilt + Blink"
        case .tailSwish:   return "Tail Swish"
        case .eyesClosed:  return "Eyes Closed (Rare)"
        }
    }

    var isRareQuirk: Bool {
        self == .eyesClosed
    }

    static let corePool: [BelugaIdleClip] = [
        .floatA, .dipBlink, .driftDouble, .tiltBlink, .tailSwish
    ]

    var url: URL? {
        if let mainURL = Bundle.main.url(forResource: rawValue, withExtension: "mov", subdirectory: "Clips") {
            return mainURL
        }
        return Bundle.module.url(forResource: rawValue, withExtension: "mov", subdirectory: "Clips")
    }
}

/// Manages dual AVPlayer slots for zero-seam 0.35s crossfades across the 6-clip hub-and-spoke idle bank.
@MainActor
final class BelugaIdleEngine: ObservableObject {
    @Published private(set) var currentClip: BelugaIdleClip = .floatA
    @Published private(set) var isCrossfading: Bool = false

    let playerA = AVPlayer()
    let playerB = AVPlayer()
    let layerA = AVPlayerLayer()
    let layerB = AVPlayerLayer()

    private let crossfadeDuration: Double = 0.35
    private var activeSlotIsA: Bool = true
    private var currentActiveClip: BelugaIdleClip = .floatA
    private var queuedNextClip: BelugaIdleClip = .dipBlink
    private var manualRequestedClip: BelugaIdleClip?
    private var clipsSinceRareQuirk: Int = 0

    private var timeObserverToken: Any?
    private weak var observedPlayer: AVPlayer?
    private var hasTriggeredTransitionForCurrent = false
    private var isStarted = false

    init() {
        configurePlayer(playerA, layer: layerA)
        configurePlayer(playerB, layer: layerB)
        layerA.opacity = 1.0
        layerB.opacity = 0.0
    }

    private func configurePlayer(_ player: AVPlayer, layer: AVPlayerLayer) {
        player.isMuted = true
        player.actionAtItemEnd = .pause
        player.automaticallyWaitsToMinimizeStalling = false
        layer.player = player
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = CGColor(red: 0, green: 0, blue: 0, alpha: 0)
        layer.isOpaque = false
        layer.pixelBufferAttributes = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true

        activeSlotIsA = true
        currentActiveClip = .floatA
        currentClip = .floatA
        clipsSinceRareQuirk = 1

        loadClip(.floatA, into: playerA)
        layerA.opacity = 1.0
        layerB.opacity = 0.0
        playerA.play()

        queuedNextClip = pickNextClip(after: currentActiveClip)
        preloadClip(queuedNextClip, into: playerB)
        attachTransitionObserver(to: playerA)
    }

    func requestNextClip(_ clip: BelugaIdleClip) {
        manualRequestedClip = clip
        // Immediately preload into standby slot so it plays next seamlessly
        let standbyPlayer = activeSlotIsA ? playerB : playerA
        queuedNextClip = clip
        preloadClip(clip, into: standbyPlayer)
    }

    func playClipNow(_ clip: BelugaIdleClip) {
        guard isStarted else { return }
        let standbyPlayer = activeSlotIsA ? playerB : playerA
        queuedNextClip = clip
        preloadClip(clip, into: standbyPlayer)
        // Small tick to let first frame decode before crossfading immediately
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self else { return }
            self.performCrossfade()
        }
    }

    private func loadClip(_ clip: BelugaIdleClip, into player: AVPlayer) {
        guard let url = clip.url else { return }
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func preloadClip(_ clip: BelugaIdleClip, into player: AVPlayer) {
        guard let url = clip.url else { return }
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        player.pause()
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func pickNextClip(after previous: BelugaIdleClip) -> BelugaIdleClip {
        if let manual = manualRequestedClip {
            manualRequestedClip = nil
            return manual
        }

        // Rare "Eyes Closed" quirk: eligible after at least 5 core clips (~40s), ~22% chance each beat after
        if previous != .eyesClosed && clipsSinceRareQuirk >= 5 {
            if Double.random(in: 0..<1) < 0.22 {
                clipsSinceRareQuirk = 0
                return .eyesClosed
            }
        }

        clipsSinceRareQuirk += 1
        let candidates = BelugaIdleClip.corePool.filter { $0 != previous }
        return candidates.randomElement() ?? .floatA
    }

    private func attachTransitionObserver(to player: AVPlayer) {
        removeTimeObserver()
        hasTriggeredTransitionForCurrent = false
        observedPlayer = player

        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                self?.checkTransitionTrigger(currentTime: time, player: player)
            }
        }
    }

    private func removeTimeObserver() {
        if let token = timeObserverToken, let player = observedPlayer {
            player.removeTimeObserver(token)
        }
        timeObserverToken = nil
        observedPlayer = nil
    }

    private func checkTransitionTrigger(currentTime: CMTime, player: AVPlayer) {
        guard !hasTriggeredTransitionForCurrent,
              let duration = player.currentItem?.duration,
              duration.isNumeric,
              duration.seconds > 1.0 else {
            return
        }

        let remaining = duration.seconds - currentTime.seconds
        if remaining <= crossfadeDuration {
            hasTriggeredTransitionForCurrent = true
            performCrossfade()
        }
    }

    private func performCrossfade() {
        let outgoingPlayer = activeSlotIsA ? playerA : playerB
        let incomingPlayer = activeSlotIsA ? playerB : playerA
        let outgoingLayer  = activeSlotIsA ? layerA  : layerB
        let incomingLayer  = activeSlotIsA ? layerB  : layerA

        let nextClip = queuedNextClip
        currentActiveClip = nextClip
        currentClip = nextClip
        activeSlotIsA.toggle()
        isCrossfading = true

        incomingPlayer.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        incomingPlayer.play()

        // Smooth ease-in-out cross-dissolve across the shared neutral anchor frame
        CATransaction.begin()
        CATransaction.setAnimationDuration(crossfadeDuration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        incomingLayer.opacity = 1.0
        outgoingLayer.opacity = 0.0
        CATransaction.commit()

        attachTransitionObserver(to: incomingPlayer)

        let preloadTarget = outgoingPlayer
        DispatchQueue.main.asyncAfter(deadline: .now() + crossfadeDuration + 0.08) { [weak self] in
            guard let self else { return }
            self.isCrossfading = false
            preloadTarget.pause()
            self.queuedNextClip = self.pickNextClip(after: self.currentActiveClip)
            self.preloadClip(self.queuedNextClip, into: preloadTarget)
        }
    }

    func stop() {
        removeTimeObserver()
        playerA.pause()
        playerB.pause()
        isStarted = false
    }
}
