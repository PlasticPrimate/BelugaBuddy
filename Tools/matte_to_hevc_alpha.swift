import Foundation
import AVFoundation
import CoreVideo
import CoreGraphics
import VideoToolbox
import AppKit

struct Job {
    let inputPath: String
    let outputPath: String
    let previewPath: String?
}

let brainDir = "/Users/ai/.gemini/antigravity/brain/a4a1195a-52b3-49fa-a034-e0086ece9e93"
let outDir = "/Users/ai/.gemini/antigravity/scratch/BelugaBuddy/Sources/BelugaBuddy/Resources/Clips"
try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let jobs: [Job] = [
    Job(inputPath: "\(brainDir)/beluga_idle_test_v2.mp4",      outputPath: "\(outDir)/idle_float_a.mov",       previewPath: "\(brainDir)/scratch/alpha_verify_float_a.png"),
    Job(inputPath: "\(brainDir)/beluga_idle_dip_blink.mp4",    outputPath: "\(outDir)/idle_dip_blink.mov",     previewPath: nil),
    Job(inputPath: "\(brainDir)/beluga_idle_drift_double.mp4", outputPath: "\(outDir)/idle_drift_double.mov",  previewPath: nil),
    Job(inputPath: "\(brainDir)/beluga_idle_tilt_blink.mp4",   outputPath: "\(outDir)/idle_tilt_blink.mov",    previewPath: nil),
    Job(inputPath: "\(brainDir)/beluga_idle_tail_swish.mp4",   outputPath: "\(outDir)/idle_tail_swish.mov",    previewPath: "\(brainDir)/scratch/alpha_verify_tail_swish.png"),
    Job(inputPath: "\(brainDir)/beluga_idle_eyes_closed.mp4",  outputPath: "\(outDir)/idle_eyes_closed.mov",   previewPath: nil),
]

// Crop region centered on Beluga within 1280x720 (divisible by 16)
let cropX = 240
let cropY = 72
let cropW = 800
let cropH = 576

func savePreview(bgraPremul: [UInt8], width: Int, height: Int, path: String) {
    let outW = width * 2
    let outH = height
    var rgba = [UInt8](repeating: 0, count: outW * outH * 4)

    // Left backdrop: Dark Mac desktop (#161C28)
    let darkR: Float = 22.0 / 255.0, darkG: Float = 28.0 / 255.0, darkB: Float = 40.0 / 255.0
    // Right backdrop: Sunlit pale ocean (#D8EEF8)
    let oceanR: Float = 216.0 / 255.0, oceanG: Float = 238.0 / 255.0, oceanB: Float = 248.0 / 255.0

    for y in 0..<height {
        for x in 0..<width {
            let srcIdx = (y * width + x) * 4
            let b = Float(bgraPremul[srcIdx]) / 255.0
            let g = Float(bgraPremul[srcIdx + 1]) / 255.0
            let r = Float(bgraPremul[srcIdx + 2]) / 255.0
            let a = Float(bgraPremul[srcIdx + 3]) / 255.0
            let invA = 1.0 - a

            let dstL = (y * outW + x) * 4
            rgba[dstL]     = UInt8(min(255, max(0, Int((r + darkR * invA) * 255.0))))
            rgba[dstL + 1] = UInt8(min(255, max(0, Int((g + darkG * invA) * 255.0))))
            rgba[dstL + 2] = UInt8(min(255, max(0, Int((b + darkB * invA) * 255.0))))
            rgba[dstL + 3] = 255

            let dstR = (y * outW + (x + width)) * 4
            rgba[dstR]     = UInt8(min(255, max(0, Int((r + oceanR * invA) * 255.0))))
            rgba[dstR + 1] = UInt8(min(255, max(0, Int((g + oceanG * invA) * 255.0))))
            rgba[dstR + 2] = UInt8(min(255, max(0, Int((b + oceanB * invA) * 255.0))))
            rgba[dstR + 3] = 255
        }
    }

    let cs = CGColorSpaceCreateDeviceRGB()
    if let ctx = CGContext(
        data: &rgba,
        width: outW,
        height: outH,
        bitsPerComponent: 8,
        bytesPerRow: outW * 4,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ), let cg = ctx.makeImage(),
       let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: path))
    }
}

final class MatteScratch {
    let w: Int
    let h: Int
    let n: Int
    var luma: [Float]
    var inkRaw: [UInt8]
    var barrier: [UInt8]
    var bg: [UInt8]
    var compId: [Int32]
    var fg: [UInt8]
    var alpha: [Float]
    var smoothAlpha: [Float]
    var queue: [Int]
    var compQueue: [Int]
    var outBGRA: [UInt8]

    init(w: Int, h: Int) {
        self.w = w
        self.h = h
        self.n = w * h
        self.luma = [Float](repeating: 0, count: n)
        self.inkRaw = [UInt8](repeating: 0, count: n)
        self.barrier = [UInt8](repeating: 0, count: n)
        self.bg = [UInt8](repeating: 0, count: n)
        self.compId = [Int32](repeating: -1, count: n)
        self.fg = [UInt8](repeating: 0, count: n)
        self.alpha = [Float](repeating: 0, count: n)
        self.smoothAlpha = [Float](repeating: 0, count: n)
        self.queue = [Int](repeating: 0, count: n)
        self.compQueue = [Int](repeating: 0, count: n)
        self.outBGRA = [UInt8](repeating: 0, count: n * 4)
    }

    func buildMask(srcBase: UnsafePointer<UInt8>, srcBytesPerRow: Int, lumThresh: Float, chromaThresh: Float, dilateRadius: Int) -> Int {
        for y in 0..<h {
            let srcRow = srcBase.advanced(by: (y + cropY) * srcBytesPerRow + cropX * 4)
            let rowOff = y * w
            for x in 0..<w {
                let p = x * 4
                let b = Float(srcRow[p]) * (1.0 / 255.0)
                let g = Float(srcRow[p + 1]) * (1.0 / 255.0)
                let r = Float(srcRow[p + 2]) * (1.0 / 255.0)
                let lum = 0.299 * r + 0.587 * g + 0.114 * b
                let idx = rowOff + x
                luma[idx] = lum
                let chroma = max(r, max(g, b)) - min(r, min(g, b))
                inkRaw[idx] = (lum < lumThresh || chroma > chromaThresh) ? 1 : 0
                barrier[idx] = 0
                bg[idx] = 0
                compId[idx] = -1
                fg[idx] = 0
            }
        }

        // 8-connected dilation seals even motion-blurred 1-2px dry-brush gaps cleanly
        for y in dilateRadius..<(h - dilateRadius) {
            let rowOff = y * w
            for x in dilateRadius..<(w - dilateRadius) {
                if inkRaw[rowOff + x] == 1 {
                    for dy in -dilateRadius...dilateRadius {
                        let dRow = (y + dy) * w
                        for dx in -dilateRadius...dilateRadius {
                            barrier[dRow + x + dx] = 1
                        }
                    }
                }
            }
        }

        // BFS exterior flood-fill from borders
        var qHead = 0
        var qTail = 0
        @inline(__always) func pushBg(_ idx: Int) {
            if bg[idx] == 0 && barrier[idx] == 0 {
                bg[idx] = 1
                queue[qTail] = idx
                qTail += 1
            }
        }
        for x in 0..<w {
            pushBg(x)
            pushBg((h - 1) * w + x)
        }
        for y in 0..<h {
            pushBg(y * w)
            pushBg(y * w + (w - 1))
        }
        while qHead < qTail {
            let idx = queue[qHead]
            qHead += 1
            let x = idx % w
            let y = idx / w
            if x > 0 { pushBg(idx - 1) }
            if x + 1 < w { pushBg(idx + 1) }
            if y > 0 { pushBg(idx - w) }
            if y + 1 < h { pushBg(idx + w) }
        }

        // Keep largest connected foreground component (the Beluga)
        var largestComp: Int32 = -1
        var largestCount = 0
        var nextComp: Int32 = 0
        for start in 0..<n {
            if bg[start] == 0 && compId[start] == -1 {
                let cid = nextComp
                nextComp += 1
                compId[start] = cid
                var ch = 0
                var ct = 1
                compQueue[0] = start
                while ch < ct {
                    let idx = compQueue[ch]
                    ch += 1
                    let x = idx % w
                    let y = idx / w
                    if x > 0 {
                        let nb = idx - 1
                        if bg[nb] == 0 && compId[nb] == -1 { compId[nb] = cid; compQueue[ct] = nb; ct += 1 }
                    }
                    if x + 1 < w {
                        let nb = idx + 1
                        if bg[nb] == 0 && compId[nb] == -1 { compId[nb] = cid; compQueue[ct] = nb; ct += 1 }
                    }
                    if y > 0 {
                        let nb = idx - w
                        if bg[nb] == 0 && compId[nb] == -1 { compId[nb] = cid; compQueue[ct] = nb; ct += 1 }
                    }
                    if y + 1 < h {
                        let nb = idx + w
                        if bg[nb] == 0 && compId[nb] == -1 { compId[nb] = cid; compQueue[ct] = nb; ct += 1 }
                    }
                }
                if ct > largestCount {
                    largestCount = ct
                    largestComp = cid
                }
            }
        }

        for i in 0..<n {
            fg[i] = (compId[i] == largestComp) ? 1 : 0
        }

        // Erode fg inward by exact dilateRadius (8-connected) so mask lands dead-on the crisp dark ink contour
        for _ in 0..<dilateRadius {
            var fgEroded = [UInt8](repeating: 0, count: n)
            for y in 1..<(h - 1) {
                let rowOff = y * w
                for x in 1..<(w - 1) {
                    let idx = rowOff + x
                    if fg[idx] == 1 &&
                       fg[idx - 1] == 1 && fg[idx + 1] == 1 &&
                       fg[idx - w] == 1 && fg[idx + w] == 1 &&
                       fg[idx - w - 1] == 1 && fg[idx - w + 1] == 1 &&
                       fg[idx + w - 1] == 1 && fg[idx + w + 1] == 1 {
                        fgEroded[idx] = 1
                    }
                }
            }
            fg = fgEroded
        }

        var count = 0
        for i in 0..<n {
            if fg[i] == 1 { count += 1 }
        }
        return count
    }

    func processFrame(srcBase: UnsafePointer<UInt8>, srcBytesPerRow: Int) -> Bool {
        // Primary crisp contour seal; automatically falls back to wider seal if motion blur ever thins an outline!
        var fgCount = buildMask(srcBase: srcBase, srcBytesPerRow: srcBytesPerRow, lumThresh: 0.72, chromaThresh: 0.08, dilateRadius: 1)
        if fgCount < 70_000 {
            fgCount = buildMask(srcBase: srcBase, srcBytesPerRow: srcBytesPerRow, lumThresh: 0.84, chromaThresh: 0.05, dilateRadius: 2)
        }

        var touchesBorder = false
        for i in 0..<n {
            alpha[i] = (fg[i] == 1) ? 1.0 : 0.0
        }
        for x in 0..<w {
            if fg[x] == 1 || fg[(h - 1) * w + x] == 1 { touchesBorder = true }
        }
        for y in 0..<h {
            if fg[y * w] == 1 || fg[y * w + (w - 1)] == 1 { touchesBorder = true }
        }

        // 5. Refine outer 2px rim alpha smoothly by luminance against white background (zero white halo on dark mode!)
        var rim1 = [UInt8](repeating: 0, count: n)
        for y in 1..<(h - 1) {
            let rowOff = y * w
            for x in 1..<(w - 1) {
                let idx = rowOff + x
                if fg[idx] == 1 {
                    if fg[idx - 1] == 0 || fg[idx + 1] == 0 || fg[idx - w] == 0 || fg[idx + w] == 0 {
                        rim1[idx] = 1
                    }
                }
            }
        }
        for y in 1..<(h - 1) {
            let rowOff = y * w
            for x in 1..<(w - 1) {
                let idx = rowOff + x
                let isRim2 = rim1[idx] == 1 || (fg[idx] == 1 && (rim1[idx - 1] == 1 || rim1[idx + 1] == 1 || rim1[idx - w] == 1 || rim1[idx + w] == 1))
                if isRim2 {
                    let lum = luma[idx]
                    if lum >= 0.82 {
                        alpha[idx] = 0.0
                    } else if lum > 0.38 {
                        alpha[idx] = min(1.0, max(0.0, (0.82 - lum) / (0.82 - 0.38)))
                    }
                }
            }
        }

        // 6. Gentle 3x3 boundary-only anti-aliasing
        smoothAlpha = alpha
        for y in 1..<(h - 1) {
            let rowOff = y * w
            for x in 1..<(w - 1) {
                let idx = rowOff + x
                let a4 = alpha[idx]
                let a0 = alpha[idx - w - 1], a1 = alpha[idx - w], a2 = alpha[idx - w + 1]
                let a3 = alpha[idx - 1],                         a5 = alpha[idx + 1]
                let a6 = alpha[idx + w - 1], a7 = alpha[idx + w], a8 = alpha[idx + w + 1]
                let mn = min(min(min(a0, a1), min(a2, a3)), min(min(a4, a5), min(min(a6, a7), a8)))
                let mx = max(max(max(a0, a1), max(a2, a3)), max(max(a4, a5), max(max(a6, a7), a8)))
                if mn < 0.99 && mx > 0.01 {
                    smoothAlpha[idx] = (a0 + 2*a1 + a2 + 2*a3 + 4*a4 + 2*a5 + a6 + 2*a7 + a8) * (1.0 / 16.0)
                }
            }
        }

        // 7. Write white-defringed premultiplied BGRA!
        // Since observed = a * trueFg + (1 - a) * 1.0, exact premul trueFg*a = clamp(observed - (1 - a), 0, a)
        for y in 0..<h {
            let srcRow = srcBase.advanced(by: (y + cropY) * srcBytesPerRow + cropX * 4)
            let rowOff = y * w
            for x in 0..<w {
                let idx = rowOff + x
                let a = smoothAlpha[idx]
                let dstP = idx * 4
                if a <= 0.01 {
                    outBGRA[dstP] = 0
                    outBGRA[dstP + 1] = 0
                    outBGRA[dstP + 2] = 0
                    outBGRA[dstP + 3] = 0
                } else if a >= 0.99 {
                    let srcP = x * 4
                    outBGRA[dstP]     = srcRow[srcP]
                    outBGRA[dstP + 1] = srcRow[srcP + 1]
                    outBGRA[dstP + 2] = srcRow[srcP + 2]
                    outBGRA[dstP + 3] = 255
                } else {
                    let srcP = x * 4
                    let obsB = Float(srcRow[srcP]) * (1.0 / 255.0)
                    let obsG = Float(srcRow[srcP + 1]) * (1.0 / 255.0)
                    let obsR = Float(srcRow[srcP + 2]) * (1.0 / 255.0)
                    let invA = 1.0 - a
                    let pb = min(a, max(0.0, obsB - invA))
                    let pg = min(a, max(0.0, obsG - invA))
                    let pr = min(a, max(0.0, obsR - invA))
                    outBGRA[dstP]     = UInt8(min(255, max(0, Int(pb * 255.0 + 0.5))))
                    outBGRA[dstP + 1] = UInt8(min(255, max(0, Int(pg * 255.0 + 0.5))))
                    outBGRA[dstP + 2] = UInt8(min(255, max(0, Int(pr * 255.0 + 0.5))))
                    outBGRA[dstP + 3] = UInt8(min(255, max(0, Int(a * 255.0 + 0.5))))
                }
            }
        }
        return touchesBorder
    }
}

func convertJob(_ job: Job, scratch: MatteScratch) throws {
    let inURL = URL(fileURLWithPath: job.inputPath)
    let outURL = URL(fileURLWithPath: job.outputPath)
    try? FileManager.default.removeItem(at: outURL)

    let asset = AVURLAsset(url: inURL)
    guard let videoTrack = asset.tracks(withMediaType: .video).first else {
        throw NSError(domain: "Matte", code: 1, userInfo: [NSLocalizedDescriptionKey: "No video track in \(job.inputPath)"])
    }

    let reader = try AVAssetReader(asset: asset)
    let readerSettings: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ]
    let readerOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: readerSettings)
    readerOutput.alwaysCopiesSampleData = false
    reader.add(readerOutput)

    let writer = try AVAssetWriter(outputURL: outURL, fileType: .mov)
    let compressionProps: [String: Any] = [
        AVVideoAverageBitRateKey: 6_000_000,
        kVTCompressionPropertyKey_TargetQualityForAlpha as String: 1.0
    ]
    let writerSettings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.hevcWithAlpha,
        AVVideoWidthKey: cropW,
        AVVideoHeightKey: cropH,
        AVVideoCompressionPropertiesKey: compressionProps
    ]
    let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: writerSettings)
    writerInput.expectsMediaDataInRealTime = false

    let adaptorAttrs: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: cropW,
        kCVPixelBufferHeightKey as String: cropH
    ]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: writerInput,
        sourcePixelBufferAttributes: adaptorAttrs
    )
    writer.add(writerInput)

    guard reader.startReading() else {
        throw reader.error ?? NSError(domain: "Matte", code: 2)
    }
    guard writer.startWriting() else {
        throw writer.error ?? NSError(domain: "Matte", code: 3)
    }
    writer.startSession(atSourceTime: .zero)

    var frameCount = 0
    var borderWarnings = 0

    while let sample = readerOutput.copyNextSampleBuffer() {
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        guard let srcBuf = CMSampleBufferGetImageBuffer(sample) else { continue }

        CVPixelBufferLockBaseAddress(srcBuf, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(srcBuf, .readOnly) }
        guard let srcBase = CVPixelBufferGetBaseAddress(srcBuf)?.assumingMemoryBound(to: UInt8.self) else { continue }
        let srcBPR = CVPixelBufferGetBytesPerRow(srcBuf)

        let touched = scratch.processFrame(srcBase: srcBase, srcBytesPerRow: srcBPR)
        if touched { borderWarnings += 1 }

        if let pPath = job.previewPath, frameCount == 60 {
            savePreview(bgraPremul: scratch.outBGRA, width: cropW, height: cropH, path: pPath)
        }

        while !writerInput.isReadyForMoreMediaData {
            Thread.sleep(forTimeInterval: 0.002)
        }

        var dstBufOpt: CVPixelBuffer?
        guard let pool = adaptor.pixelBufferPool else {
            throw NSError(domain: "Matte", code: 4, userInfo: [NSLocalizedDescriptionKey: "No pixelBufferPool"])
        }
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &dstBufOpt)
        guard let dstBuf = dstBufOpt else { continue }

        CVPixelBufferLockBaseAddress(dstBuf, [])
        if let dstBase = CVPixelBufferGetBaseAddress(dstBuf)?.assumingMemoryBound(to: UInt8.self) {
            let dstBPR = CVPixelBufferGetBytesPerRow(dstBuf)
            scratch.outBGRA.withUnsafeBytes { raw in
                let srcPtr = raw.baseAddress!.assumingMemoryBound(to: UInt8.self)
                for y in 0..<cropH {
                    memcpy(dstBase.advanced(by: y * dstBPR), srcPtr.advanced(by: y * cropW * 4), cropW * 4)
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(dstBuf, [])

        if !adaptor.append(dstBuf, withPresentationTime: pts) {
            throw writer.error ?? NSError(domain: "Matte", code: 5, userInfo: [NSLocalizedDescriptionKey: "Append failed at frame \(frameCount)"])
        }
        frameCount += 1
    }

    writerInput.markAsFinished()
    let sema = DispatchSemaphore(value: 0)
    writer.finishWriting { sema.signal() }
    sema.wait()

    if writer.status != .completed {
        throw writer.error ?? NSError(domain: "Matte", code: 6, userInfo: [NSLocalizedDescriptionKey: "Writer status: \(writer.status.rawValue)"])
    }
    let attrs = try FileManager.default.attributesOfItem(atPath: job.outputPath)
    let sizeKB = (attrs[.size] as? Int ?? 0) / 1024
    print("OK \(URL(fileURLWithPath: job.outputPath).lastPathComponent): \(frameCount) frames, \(sizeKB) KB, borderWarnings=\(borderWarnings)")
}

let scratch = MatteScratch(w: cropW, h: cropH)
let t0 = Date()
for job in jobs {
    try convertJob(job, scratch: scratch)
}
let elapsed = Date().timeIntervalSince(t0)
print(String(format: "ALL DONE in %.2fs", elapsed))
