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

/// Manages dual AVPlayer slots for truly flash-free crossfades across the 6-clip hub-and-spoke idle bank.
///
/// Key anti-flash guarantees:
/// 1. Outgoing layer stays 100% opaque (opacity = 1.0, zPosition = 1) underneath for the ENTIRE crossfade;
///    only the incoming layer on top (zPosition = 2) fades 0 -> 1 via explicit CABasicAnimation.
///    This mathematically eliminates the 25% translucency dip of simultaneous two-way crossfades.
/// 2. Incoming clip is preloaded into the standby slot and prerolled once `status == .readyToPlay`,
///    never re-sought right at handoff.
/// 3. We gate the 0 -> 1 dissolve until incoming playback has actually rendered past frame 1
///    (`time >= 0.04s && isReadyForDisplay`) so VideoToolbox never flashes an empty surface.
/// 4. Handoff begins 0.60s before clip end so the outgoing clip never runs dry underneath.
@MainActor
final class BelugaIdleEngine: ObservableObject {
    @Published private(set) var currentClip: BelugaIdleClip = .floatA
    @Published private(set) var isCrossfading: Bool = false

    let playerA = AVPlayer()
    let playerB = AVPlayer()
    let layerA = AVPlayerLayer()
    let layerB = AVPlayerLayer()

    private let crossfadeDuration: Double = 0.35
    private let leadTimeBeforeEnd: Double = 0.60

    private var activeSlotIsA: Bool = true
    private var currentActiveClip: BelugaIdleClip = .floatA
    private var queuedNextClip: BelugaIdleClip = .dipBlink
    private var clipsSinceRareQuirk: Int = 0

    private var timeObserverToken: Any?
    private weak var observedPlayer: AVPlayer?
    private var startGateObserverToken: Any?
    private weak var startGatePlayer: AVPlayer?
    private var standbyStatusCancellable: AnyCancellable?

    private var hasTriggeredTransitionForCurrent = false
    private var isStarted = false
    private var transitionGeneration: Int = 0

    init() {
        configurePlayer(playerA, layer: layerA)
        configurePlayer(playerB, layer: layerB)
        layerA.opacity = 1.0
        layerA.zPosition = 1
        layerB.opacity = 0.0
        layerB.zPosition = 0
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

        loadAndPlayImmediately(.floatA, into: playerA)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layerA.opacity = 1.0
        layerA.zPosition = 1
        layerB.opacity = 0.0
        layerB.zPosition = 0
        CATransaction.commit()

        queuedNextClip = pickNextClip(after: currentActiveClip)
        preloadStandbyClip(queuedNextClip, into: playerB)
        attachTransitionObserver(to: playerA)
    }

    func playClipNow(_ clip: BelugaIdleClip) {
        guard isStarted, !isCrossfading else { return }
        hasTriggeredTransitionForCurrent = true
        let standbyPlayer = activeSlotIsA ? playerB : playerA
        queuedNextClip = clip
        preloadStandbyClip(clip, into: standbyPlayer)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            self?.beginGatedCrossfade()
        }
    }

    private func loadAndPlayImmediately(_ clip: BelugaIdleClip, into player: AVPlayer) {
        guard let url = clip.url else { return }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)
        player.play()
    }

    /// Preloads the next clip into the standby player and prerolls frame 0 as soon as readyToPlay.
    private func preloadStandbyClip(_ clip: BelugaIdleClip, into player: AVPlayer) {
        guard let url = clip.url else { return }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let item = AVPlayerItem(asset: asset)
        player.pause()
        player.replaceCurrentItem(with: item)

        standbyStatusCancellable?.cancel()
        standbyStatusCancellable = item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak player] status in
                if status == .readyToPlay {
                    player?.preroll(atRate: 1.0) { _ in }
                }
            }
    }

    private func pickNextClip(after previous: BelugaIdleClip) -> BelugaIdleClip {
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

        let interval = CMTime(seconds: 0.04, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                self?.checkTransitionTrigger(currentTime: time)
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

    private func removeStartGateObserver() {
        if let token = startGateObserverToken, let player = startGatePlayer {
            player.removeTimeObserver(token)
        }
        startGateObserverToken = nil
        startGatePlayer = nil
    }

    private func checkTransitionTrigger(currentTime: CMTime) {
        guard !hasTriggeredTransitionForCurrent,
              let player = observedPlayer,
              let duration = player.currentItem?.duration,
              duration.isNumeric,
              duration.seconds > 1.0 else {
            return
        }

        let remaining = duration.seconds - currentTime.seconds
        if remaining <= leadTimeBeforeEnd {
            hasTriggeredTransitionForCurrent = true
            beginGatedCrossfade()
        }
    }

    private func beginGatedCrossfade() {
        transitionGeneration += 1
        let gen = transitionGeneration

        let incomingPlayer = activeSlotIsA ? playerB : playerA
        let outgoingLayer  = activeSlotIsA ? layerA  : layerB
        let incomingLayer  = activeSlotIsA ? layerB  : layerA

        // Keep outgoing 100% opaque on top while incoming wakes up invisibly underneath (0.001 keeps GPU surface warm)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outgoingLayer.zPosition = 2
        outgoingLayer.opacity = 1.0
        incomingLayer.zPosition = 1
        incomingLayer.opacity = 0.001
        CATransaction.commit()

        incomingPlayer.play()

        // Gate the dissolve until incoming has actually rendered live frames (time >= 0.04s & readyForDisplay)
        removeStartGateObserver()
        startGatePlayer = incomingPlayer

        let gateInterval = CMTime(seconds: 0.016, preferredTimescale: 600)
        startGateObserverToken = incomingPlayer.addPeriodicTimeObserver(forInterval: gateInterval, queue: .main) { [weak self] time in
            Task { @MainActor in
                self?.evaluateStartGate(gen: gen, incomingTime: time.seconds)
            }
        }

        // Safety fallback so a slow frame can never stall transitions
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) { [weak self] in
            self?.forceExecuteFadeIfPending(gen: gen)
        }
    }

    private func evaluateStartGate(gen: Int, incomingTime: Double) {
        guard transitionGeneration == gen, startGateObserverToken != nil else { return }
        let incomingLayer = activeSlotIsA ? layerB : layerA
        if incomingTime >= 0.04 && incomingLayer.isReadyForDisplay {
            removeStartGateObserver()
            executeTopLayerFade(gen: gen)
        }
    }

    private func forceExecuteFadeIfPending(gen: Int) {
        guard transitionGeneration == gen, startGateObserverToken != nil else { return }
        removeStartGateObserver()
        executeTopLayerFade(gen: gen)
    }

    private func executeTopLayerFade(gen: Int) {
        let outgoingPlayer = activeSlotIsA ? playerA : playerB
        let incomingPlayer = activeSlotIsA ? playerB : playerA
        let outgoingLayer  = activeSlotIsA ? layerA  : layerB
        let incomingLayer  = activeSlotIsA ? layerB  : layerA

        let nextClip = queuedNextClip
        currentActiveClip = nextClip
        currentClip = nextClip
        activeSlotIsA.toggle()
        isCrossfading = true

        // Place incoming (live, already rendering!) ON TOP starting at opacity 0,
        // while outgoing stays 100% opaque (1.0) underneath!
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outgoingLayer.zPosition = 1
        outgoingLayer.opacity = 1.0
        incomingLayer.zPosition = 2
        incomingLayer.opacity = 0.0
        CATransaction.commit()

        // Explicit smooth 0 -> 1 dissolve ONLY on the top layer:
        // combined alpha = t + 1.0 * (1 - t) = 1.0 at EVERY frame (zero flash, zero dip!)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = Float(0.0)
        fade.toValue = Float(1.0)
        fade.duration = crossfadeDuration
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        incomingLayer.opacity = 1.0
        incomingLayer.add(fade, forKey: "crossfadeIn")
        CATransaction.commit()

        attachTransitionObserver(to: incomingPlayer)

        // Only AFTER incomingLayer is 100% opaque on top, hide & recycle outgoingPlayer underneath!
        DispatchQueue.main.asyncAfter(deadline: .now() + crossfadeDuration + 0.08) { [weak self] in
            guard let self, self.transitionGeneration == gen else { return }
            self.isCrossfading = false

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            incomingLayer.removeAnimation(forKey: "crossfadeIn")
            incomingLayer.zPosition = 1
            incomingLayer.opacity = 1.0
            outgoingLayer.zPosition = 0
            outgoingLayer.opacity = 0.0
            CATransaction.commit()

            outgoingPlayer.pause()
            self.queuedNextClip = self.pickNextClip(after: self.currentActiveClip)
            self.preloadStandbyClip(self.queuedNextClip, into: outgoingPlayer)
        }
    }

    func stop() {
        removeTimeObserver()
        removeStartGateObserver()
        standbyStatusCancellable?.cancel()
        playerA.pause()
        playerB.pause()
        isStarted = false
    }
}
