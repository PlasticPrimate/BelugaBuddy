import Foundation
import AVFoundation
import CoreGraphics
import CoreVideo
import QuartzCore

enum BelugaIdleClip: String, CaseIterable, Identifiable, Sendable {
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

    static let corePool: [BelugaIdleClip] = [
        .floatA, .dipBlink, .driftDouble, .tiltBlink, .tailSwish
    ]

    var url: URL? {
        if let mainURL = Bundle.main.url(forResource: rawValue, withExtension: "mov", subdirectory: "Clips") {
            return mainURL
        }
        return Bundle.module.url(forResource: rawValue, withExtension: "mov", subdirectory: "Clips")
    }

    /// Exact measured lead-in trim per clip (cuts frozen start frames so motion begins immediately).
    var trimStartFrames: Int {
        switch self {
        case .dipBlink:   return 1
        case .floatA:     return 3
        case .tiltBlink:  return 3
        case .eyesClosed: return 4
        case .driftDouble: return 7
        case .tailSwish:   return 7
        }
    }

    /// Exact measured tail trim per clip (cuts the 19–31 nearly-frozen Omni hold frames at the end).
    var trimEndFrames: Int {
        switch self {
        case .floatA:      return 36
        case .dipBlink:    return 31
        case .driftDouble: return 23
        case .tiltBlink:   return 24
        case .tailSwish:   return 36
        case .eyesClosed:  return 20
        }
    }
}

private struct RawBGRAFrame {
    let width: Int
    let height: Int
    let bytes: [UInt8]
}

private struct DecodedFrame: @unchecked Sendable {
    let image: CGImage
    let clip: BelugaIdleClip
    let isBlending: Bool
}

/// Thread-safe background producer that decodes HEVC-with-Alpha `.mov` clips into an 18-frame
/// ring buffer, automatically trimming frozen Omni hold frames and performing exact in-memory
/// 4-frame linear RGBA micro-blends across clip boundaries.
private final class FrameRingProducer: @unchecked Sendable {
    private let decodeQueue = DispatchQueue(label: "com.belugabuddy.framedecoder", qos: .userInitiated)
    private let lock = NSLock()

    private let blendFramesCount = 4
    private let ringTargetCount = 18

    private var frameBuffer: [DecodedFrame] = []
    private var requestedNextClip: BelugaIdleClip?
    private var requestImmediateSwitch = false
    private var stopRequested = false

    func start() {
        lock.lock()
        stopRequested = false
        lock.unlock()
        decodeQueue.async { [weak self] in
            self?.runLoop()
        }
    }

    func stop() {
        lock.lock()
        stopRequested = true
        frameBuffer.removeAll()
        lock.unlock()
    }

    func requestImmediate(_ clip: BelugaIdleClip) {
        lock.lock()
        requestedNextClip = clip
        requestImmediateSwitch = true
        lock.unlock()
    }

    func popFrame() -> DecodedFrame? {
        lock.lock()
        defer { lock.unlock() }
        return frameBuffer.isEmpty ? nil : frameBuffer.removeFirst()
    }

    private func isStopped() -> Bool {
        lock.lock()
        let s = stopRequested
        lock.unlock()
        return s
    }

    private func runLoop() {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)

        var currentClip: BelugaIdleClip = .floatA
        var clipsSinceRare = 1
        var currentReader = ClipFrameReader(clip: currentClip)
        var pendingTailFrames: [RawBGRAFrame] = []

        func pickNextClip(after prev: BelugaIdleClip) -> BelugaIdleClip {
            lock.lock()
            let manual = requestedNextClip
            requestedNextClip = nil
            lock.unlock()
            if let manual { return manual }

            if prev != .eyesClosed && clipsSinceRare >= 5 {
                if Double.random(in: 0..<1) < 0.22 {
                    clipsSinceRare = 0
                    return .eyesClosed
                }
            }
            clipsSinceRare += 1
            let pool = BelugaIdleClip.corePool.filter { $0 != prev }
            return pool.randomElement() ?? .floatA
        }

        func makeCGImage(from raw: RawBGRAFrame) -> CGImage? {
            let data = Data(raw.bytes)
            guard let provider = CGDataProvider(data: data as CFData) else { return nil }
            return CGImage(
                width: raw.width,
                height: raw.height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: raw.width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo,
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
            )
        }

        func blendFrames(_ a: RawBGRAFrame, _ b: RawBGRAFrame, t: Float) -> RawBGRAFrame {
            guard a.width == b.width, a.height == b.height, a.bytes.count == b.bytes.count else {
                return t < 0.5 ? a : b
            }
            let count = a.bytes.count
            var out = [UInt8](repeating: 0, count: count)
            let wB = Int(t * 256.0)
            let wA = 256 - wB
            a.bytes.withUnsafeBufferPointer { ptrA in
                b.bytes.withUnsafeBufferPointer { ptrB in
                    out.withUnsafeMutableBufferPointer { ptrOut in
                        for i in 0..<count {
                            ptrOut[i] = UInt8((Int(ptrA[i]) * wA + Int(ptrB[i]) * wB) >> 8)
                        }
                    }
                }
            }
            return RawBGRAFrame(width: a.width, height: a.height, bytes: out)
        }

        func enqueue(_ frame: DecodedFrame) {
            while !isStopped() {
                lock.lock()
                let count = frameBuffer.count
                let immediate = requestImmediateSwitch
                if count < ringTargetCount || immediate {
                    frameBuffer.append(frame)
                    lock.unlock()
                    return
                }
                lock.unlock()
                Thread.sleep(forTimeInterval: 0.01)
            }
        }

        while !isStopped() {
            lock.lock()
            let wantsImmediate = requestImmediateSwitch
            if wantsImmediate {
                requestImmediateSwitch = false
                if frameBuffer.count > 2 {
                    frameBuffer.removeLast(frameBuffer.count - 2)
                }
            }
            lock.unlock()

            if wantsImmediate {
                pendingTailFrames.removeAll(keepingCapacity: true)
                for _ in 0..<3 {
                    if let f = currentReader.nextFrame() { pendingTailFrames.append(f) }
                }
                currentClip = pickNextClip(after: currentClip)
                currentReader = ClipFrameReader(clip: currentClip)
            }

            if !pendingTailFrames.isEmpty {
                let n = pendingTailFrames.count
                for i in 0..<n {
                    let outRaw = pendingTailFrames[i]
                    let inRaw = currentReader.nextFrame() ?? outRaw
                    let t = Float(i + 1) / Float(n + 1)
                    let blended = blendFrames(outRaw, inRaw, t: t)
                    if let cg = makeCGImage(from: blended) {
                        enqueue(DecodedFrame(image: cg, clip: currentClip, isBlending: true))
                    }
                }
                pendingTailFrames.removeAll(keepingCapacity: true)
                continue
            }

            if let raw = currentReader.nextFrame() {
                if currentReader.remainingActiveFrames < blendFramesCount {
                    pendingTailFrames.append(raw)
                    while let tail = currentReader.nextFrame() {
                        pendingTailFrames.append(tail)
                    }
                    currentClip = pickNextClip(after: currentClip)
                    currentReader = ClipFrameReader(clip: currentClip)
                } else {
                    if let cg = makeCGImage(from: raw) {
                        enqueue(DecodedFrame(image: cg, clip: currentClip, isBlending: false))
                    }
                }
            } else {
                currentClip = pickNextClip(after: currentClip)
                currentReader = ClipFrameReader(clip: currentClip)
            }
        }
    }
}

/// Presents pre-decoded frames onto ONE single CALayer at exact 24fps:
/// - Zero freezes between clips
/// - Zero partial-transparency flashes
/// - Zero double-outline ghosting
@MainActor
final class BelugaIdleEngine: ObservableObject {
    @Published private(set) var currentClip: BelugaIdleClip = .floatA
    @Published private(set) var isCrossfading: Bool = false

    let displayLayer = CALayer()

    private let fps: Double = 24.0
    private let producer = FrameRingProducer()
    private var displayTimer: DispatchSourceTimer?
    private var isRunning = false

    init() {
        displayLayer.contentsGravity = .resizeAspect
        displayLayer.backgroundColor = CGColor(red: 0, green: 0, blue: 0, alpha: 0)
        displayLayer.isOpaque = false
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        producer.start()

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 0.12, repeating: 1.0 / fps, leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in
            self?.presentNextFrame()
        }
        timer.resume()
        displayTimer = timer
    }

    func playClipNow(_ clip: BelugaIdleClip) {
        producer.requestImmediate(clip)
    }

    func stop() {
        isRunning = false
        displayTimer?.cancel()
        displayTimer = nil
        producer.stop()
    }

    private func presentNextFrame() {
        guard let frame = producer.popFrame() else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.contents = frame.image
        CATransaction.commit()

        if currentClip != frame.clip {
            currentClip = frame.clip
        }
        if isCrossfading != frame.isBlending {
            isCrossfading = frame.isBlending
        }
    }
}

/// Streams active frames of a single HEVC-with-Alpha `.mov`, trimming frozen start/end hold frames.
private final class ClipFrameReader {
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private let maxActiveFrames: Int
    private var activeFramesEmitted = 0

    var remainingActiveFrames: Int {
        max(0, maxActiveFrames - activeFramesEmitted)
    }

    init(clip: BelugaIdleClip) {
        let totalApprox = 192
        self.maxActiveFrames = max(24, totalApprox - clip.trimStartFrames - clip.trimEndFrames)

        guard let url = clip.url else { return }
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first,
              let r = try? AVAssetReader(asset: asset) else { return }

        let settings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        out.alwaysCopiesSampleData = false
        r.add(out)
        guard r.startReading() else { return }

        self.reader = r
        self.output = out

        for _ in 0..<clip.trimStartFrames {
            _ = out.copyNextSampleBuffer()
        }
    }

    func nextFrame() -> RawBGRAFrame? {
        guard activeFramesEmitted < maxActiveFrames,
              let out = output,
              let sample = out.copyNextSampleBuffer(),
              let buf = CMSampleBufferGetImageBuffer(sample) else {
            reader?.cancelReading()
            reader = nil
            output = nil
            return nil
        }

        activeFramesEmitted += 1
        CVPixelBufferLockBaseAddress(buf, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }

        let w = CVPixelBufferGetWidth(buf)
        let h = CVPixelBufferGetHeight(buf)
        let bpr = CVPixelBufferGetBytesPerRow(buf)
        guard let base = CVPixelBufferGetBaseAddress(buf) else { return nil }

        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { dstRaw in
            let dst = dstRaw.baseAddress!
            if bpr == w * 4 {
                memcpy(dst, base, w * h * 4)
            } else {
                for y in 0..<h {
                    memcpy(dst.advanced(by: y * w * 4), base.advanced(by: y * bpr), w * 4)
                }
            }
        }
        return RawBGRAFrame(width: w, height: h, bytes: bytes)
    }
}
