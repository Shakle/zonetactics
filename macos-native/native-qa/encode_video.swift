#!/usr/bin/env swift
import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO

struct FrameEntry {
    let path: URL
    let ptsMs: Int64
    let width: Int
    let height: Int
}

func fail(_ msg: String) -> Never {
    fputs("encode_video error: \(msg)\n", stderr)
    exit(1)
}

let args = CommandLine.arguments
guard args.count >= 3 else {
    fail("Usage: encode_video.swift <screenshots_dir> <output_mp4> [default_fps]")
}

let shotsDir = URL(fileURLWithPath: args[1], isDirectory: true)
let outputURL = URL(fileURLWithPath: args[2])
let defaultFps = args.count >= 4 ? max(1, min(60, Int(args[3]) ?? 30)) : 30
let fm = FileManager.default

func loadImageSize(_ url: URL) -> (Int, Int)? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
          let w = props[kCGImagePropertyPixelWidth] as? Int,
          let h = props[kCGImagePropertyPixelHeight] as? Int,
          w > 0, h > 0 else {
        return nil
    }
    return (w, h)
}

var entries: [FrameEntry] = []
let manifestURL = shotsDir.appendingPathComponent("vid_manifest.tsv")
if fm.fileExists(atPath: manifestURL.path),
   let rawManifest = try? String(contentsOf: manifestURL, encoding: .utf8) {
    for line in rawManifest.split(whereSeparator: \.isNewline) {
        let cols = line.split(separator: "\t")
        guard cols.count >= 4,
              let idx = Int(cols[0]),
              let pts = Int64(cols[1]),
              let w = Int(cols[2]),
              let h = Int(cols[3]) else { continue }
        let fname = String(format: "vid_%05d.jpg", idx)
        let fpath = shotsDir.appendingPathComponent(fname)
        if fm.fileExists(atPath: fpath.path) {
            entries.append(FrameEntry(path: fpath, ptsMs: pts, width: w, height: h))
        }
    }
}

if entries.isEmpty {
    guard let list = try? fm.contentsOfDirectory(at: shotsDir, includingPropertiesForKeys: nil) else {
        fail("Cannot read directory \(shotsDir.path)")
    }
    let jpgs = list.filter { $0.lastPathComponent.hasPrefix("vid_") && $0.pathExtension.lowercased() == "jpg" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    for (i, url) in jpgs.enumerated() {
        if let (w, h) = loadImageSize(url) {
            let pts = Int64(i) * 1000 / Int64(defaultFps)
            entries.append(FrameEntry(path: url, ptsMs: pts, width: w, height: h))
        }
    }
}

guard !entries.isEmpty else {
    fail("No captured video frames found in \(shotsDir.path)")
}

// H.264 requires even width/height
let targetWidth = (entries[0].width / 2) * 2
let targetHeight = (entries[0].height / 2) * 2
guard targetWidth >= 16, targetHeight >= 16 else {
    fail("Invalid frame dimensions \(entries[0].width)x\(entries[0].height)")
}

try? fm.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try? fm.removeItem(at: outputURL)

// Export 4 evenly spaced preview keyframes alongside output mp4
let previewDir = outputURL.deletingLastPathComponent()
let fractions = [0.18, 0.44, 0.70, 0.90]
for (idx, frac) in fractions.enumerated() {
    let pick = min(entries.count - 1, max(0, Int(Double(entries.count - 1) * frac)))
    let dst = previewDir.appendingPathComponent(String(format: "preview_%02d.jpg", idx + 1))
    try? fm.removeItem(at: dst)
    try? fm.copyItem(at: entries[pick].path, to: dst)
}

guard let writer = try? AVAssetWriter(outputURL: outputURL, fileType: .mp4) else {
    fail("Could not create AVAssetWriter for \(outputURL.path)")
}

let videoSettings: [String: Any] = [
    AVVideoCodecKey: AVVideoCodecType.h264,
    AVVideoWidthKey: targetWidth,
    AVVideoHeightKey: targetHeight,
    AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: 12_000_000,
        AVVideoMaxKeyFrameIntervalKey: 60,
        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
    ],
]

let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
input.expectsMediaDataInRealTime = false

let pixelAttrs: [String: Any] = [
    kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
    kCVPixelBufferWidthKey as String: targetWidth,
    kCVPixelBufferHeightKey as String: targetHeight,
]
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: pixelAttrs)

guard writer.canAdd(input) else {
    fail("Cannot add video input to AVAssetWriter")
}
writer.add(input)

guard writer.startWriting() else {
    fail("writer.startWriting failed: \(writer.error?.localizedDescription ?? "unknown")")
}
writer.startSession(atSourceTime: .zero)

let colorSpace = CGColorSpaceCreateDeviceRGB()
let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

var prevPtsMs: Int64 = -1
var appendedCount = 0
var lastValidPtsMs: Int64 = 0

for entry in entries {
    while !input.isReadyForMoreMediaData {
        Thread.sleep(forTimeInterval: 0.005)
    }

    var ptsMs = entry.ptsMs
    if ptsMs <= prevPtsMs {
        ptsMs = prevPtsMs + 1
    }
    prevPtsMs = ptsMs

    let appended: Bool = autoreleasepool {
        guard let src = CGImageSourceCreateWithURL(entry.path as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return true // skip unreadable frame rather than aborting
        }
        var optBuffer: CVPixelBuffer?
        guard let pool = adaptor.pixelBufferPool else {
            return false
        }
        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &optBuffer)
        guard status == kCVReturnSuccess, let pb = optBuffer else {
            return false
        }

        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let baseAddr = CVPixelBufferGetBaseAddress(pb) else {
            return false
        }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pb)
        guard let ctx = CGContext(
            data: baseAddr,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return false
        }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))

        let cmTime = CMTime(value: ptsMs, timescale: 1000)
        lastValidPtsMs = ptsMs
        return adaptor.append(pb, withPresentationTime: cmTime)
    }

    if !appended {
        fail("Failed appending frame at \(ptsMs)ms: \(writer.error?.localizedDescription ?? "unknown")")
    }
    appendedCount += 1
}

let endMs = max(lastValidPtsMs + Int64(1000 / defaultFps), 100)
input.markAsFinished()
writer.endSession(atSourceTime: CMTime(value: endMs, timescale: 1000))

let sem = DispatchSemaphore(value: 0)
writer.finishWriting {
    sem.signal()
}
sem.wait()

guard writer.status == .completed else {
    fail("AVAssetWriter failed (\(writer.status.rawValue)): \(writer.error?.localizedDescription ?? "unknown")")
}

let attrs = try? fm.attributesOfItem(atPath: outputURL.path)
let bytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
let durationS = Double(endMs) / 1000.0
print(String(format: "{\"ok\":true,\"frames\":%d,\"duration_s\":%.3f,\"width\":%d,\"height\":%d,\"bytes\":%lld}",
             appendedCount, durationS, targetWidth, targetHeight, bytes))
