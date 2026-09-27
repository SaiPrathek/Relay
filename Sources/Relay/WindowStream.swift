import Accelerate
import CoreImage
import CoreMedia
import RelayCore
import ScreenCaptureKit

/// Streams one window with ScreenCaptureKit. macOS reports which parts of each frame
/// changed, so an unchanged window costs nothing and a change is noticed within one
/// frame instead of at the next polling interval.
final class WindowStream: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    struct Frame: @unchecked Sendable {
        let buffer: CVPixelBuffer
        /// Changed areas, normalised to the frame (0–1, top-left origin).
        let dirty: [CGRect]
        /// The window changed size, so earlier field positions no longer apply.
        let resized: Bool
        let at: Date

        func image() -> CGImage? {
            WindowStream.imageContext.createCGImage(CIImage(cvPixelBuffer: buffer),
                                                    from: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer),
                                                                 height: CVPixelBufferGetHeight(buffer)))
        }

        /// Share of the frame that changed (0–1).
        var coverage: Double { FrameTrigger.coverage(dirty) }

        /// The same frame on a buffer of its own, so a queued frame does not hold one of
        /// the stream's few buffers (the stream stops delivering when they run out).
        func copied() -> Frame? {
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
            var copy: CVPixelBuffer?
            guard CVPixelBufferCreate(nil, width, height, CVPixelBufferGetPixelFormatType(buffer),
                                      [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &copy) == kCVReturnSuccess,
                  let copy, let source = CVPixelBufferGetBaseAddress(buffer) else { return nil }
            CVPixelBufferLockBaseAddress(copy, [])
            defer { CVPixelBufferUnlockBaseAddress(copy, []) }
            guard let target = CVPixelBufferGetBaseAddress(copy) else { return nil }
            let sourceRow = CVPixelBufferGetBytesPerRow(buffer), targetRow = CVPixelBufferGetBytesPerRow(copy)
            for y in 0..<height {
                memcpy(target + y * targetRow, source + y * sourceRow, min(sourceRow, targetRow))
            }
            return Frame(buffer: copy, dirty: dirty, resized: resized, at: at)
        }
    }

    static let imageContext = CIContext(options: [.cacheIntermediates: false])

    var onFrame: ((Frame) -> Void)?
    var onStop: ((Error) -> Void)?

    private let queue = DispatchQueue(label: "edu.cse518.relay.stream")
    private var stream: SCStream?
    // Touched only on `queue`.
    private var lastContentSize: CGSize?
    private var loggedFrames = 0
    private var previousGrid: [UInt8]?
    static let gridWidth = 128, gridHeight = 80

    func start(window: SCWindow, fps: Double) async throws {
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window),
                              configuration: Self.configuration(size: window.frame.size, fps: fps), delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        // Assigned before starting, so a stop() during the start is not lost.
        self.stream = stream
        try await stream.startCapture()
        if self.stream !== stream { try? await stream.stopCapture() }
    }

    func update(size: CGSize, fps: Double) {
        guard let stream else { return }
        let config = Self.configuration(size: size, fps: fps)
        Task { try? await stream.updateConfiguration(config) }
    }

    func stop() {
        guard let stream else { return }
        self.stream = nil
        Task { try? await stream.stopCapture() }
    }

    static func configuration(size: CGSize, fps: Double) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        // Retina resolution for legible text, with the long side capped at 2400 px.
        let scale = min(2, 2400 / max(size.width, size.height, 1))
        config.width = max(2, Int(size.width * scale))
        config.height = max(2, Int(size.height * scale))
        config.minimumFrameInterval = CMTime(seconds: 1 / max(fps, 0.1), preferredTimescale: 600)
        // Frames held by readers must not starve the stream (it stops delivering at the limit).
        config.queueDepth = 8
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        return config
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let info = attachments.first,
              let rawStatus = info[.status] as? Int,
              SCFrameStatus(rawValue: rawStatus) == .complete,
              let buffer = sampleBuffer.imageBuffer
        else { return }
        let width = CGFloat(CVPixelBufferGetWidth(buffer)), height = CGFloat(CVPixelBufferGetHeight(buffer))
        let content = (info[.contentRect] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
        let scale = (info[.scaleFactor] as? CGFloat) ?? 1
        // ScreenCaptureKit's dirty rects are often the whole window (browsers repaint
        // their entire surface), so compare the frame with the previous one on a fine
        // brightness grid to find what actually changed.
        guard let grid = Self.grid(buffer) else { return }
        let dirty: [CGRect]
        if let previous = previousGrid, previous.count == grid.count {
            dirty = Self.changedRects(previous, grid)
        } else {
            dirty = [CGRect(x: 0, y: 0, width: 1, height: 1)]
        }
        // Compared with the last frame that counted as a change, so a slow fade or drift
        // still adds up to a change instead of staying below the threshold forever.
        guard !dirty.isEmpty else { return }
        previousGrid = grid
        let resized = content.map { c in lastContentSize.map { abs($0.width - c.width) > 1 || abs($0.height - c.height) > 1 } ?? false } ?? false
        if let content { lastContentSize = content.size }
        loggedFrames += 1
        if loggedFrames <= 2 {
            let area = dirty.reduce(0) { $0 + $1.width * $1.height }
            Diagnostics.log(String(format: "stream frame %dx%d content=%@ scale=%.1f changed=%.1f%% in %d runs",
                                   Int(width), Int(height), content.map { "\($0.size)" } ?? "-", scale, area * 100, dirty.count))
        }
        onFrame?(Frame(buffer: buffer, dirty: dirty, resized: resized, at: Date()))
    }

    /// The frame on a small colour grid (three channels per cell), resampled with proper
    /// filtering so a single changed character still changes its cell, and a status dot
    /// turning from red to green (similar brightness) still counts.
    static func grid(_ buffer: CVPixelBuffer) -> [UInt8]? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        var source = vImage_Buffer(data: base, height: vImagePixelCount(CVPixelBufferGetHeight(buffer)),
                                   width: vImagePixelCount(CVPixelBufferGetWidth(buffer)),
                                   rowBytes: CVPixelBufferGetBytesPerRow(buffer))
        var scaled = [UInt8](repeating: 0, count: gridWidth * gridHeight * 4)
        let error = scaled.withUnsafeMutableBytes { bytes -> vImage_Error in
            var target = vImage_Buffer(data: bytes.baseAddress, height: vImagePixelCount(gridHeight),
                                       width: vImagePixelCount(gridWidth), rowBytes: gridWidth * 4)
            return vImageScale_ARGB8888(&source, &target, nil, vImage_Flags(kvImageHighQualityResampling))
        }
        guard error == kvImageNoError else { return nil }
        var channels = [UInt8](repeating: 0, count: gridWidth * gridHeight * 3)
        for i in 0..<gridWidth * gridHeight {
            channels[i * 3] = scaled[i * 4]
            channels[i * 3 + 1] = scaled[i * 4 + 1]
            channels[i * 3 + 2] = scaled[i * 4 + 2]
        }
        return channels
    }

    /// Changed cells, merged into runs along each row, normalised to the frame.
    static func changedRects(_ a: [UInt8], _ b: [UInt8], threshold: Int = 4) -> [CGRect] {
        var rects: [CGRect] = []
        let cw = 1 / CGFloat(gridWidth), ch = 1 / CGFloat(gridHeight)
        for y in 0..<gridHeight {
            var start: Int?
            for x in 0...gridWidth {
                let i = (y * gridWidth + x) * 3
                // The largest difference in any one channel.
                let changed = x < gridWidth && max(abs(Int(a[i]) - Int(b[i])), abs(Int(a[i + 1]) - Int(b[i + 1])),
                                                   abs(Int(a[i + 2]) - Int(b[i + 2]))) >= threshold
                if changed, start == nil { start = x }
                if !changed, let s = start {
                    rects.append(CGRect(x: CGFloat(s) * cw, y: CGFloat(y) * ch, width: CGFloat(x - s) * cw, height: ch))
                    start = nil
                }
            }
        }
        return rects
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStop?(error)
    }
}

extension WatchTarget {
    /// The window's current frame, or nil when it no longer exists. Cheap enough to
    /// call every second.
    /// Whether the window is on the current Space and not minimised.
    static func isOnScreen(_ windowID: CGWindowID) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]],
              let info = list.first else { return false }
        return (info[kCGWindowIsOnscreen as String] as? Bool) ?? false
    }

    enum Visibility: Equatable {
        case visible
        /// On screen but entirely under other windows; many apps stop drawing then.
        case covered
        /// Minimised, on another Space or in Stage Manager's side strip: not drawn at all.
        case hidden
    }

    /// Whether macOS is drawing the window. Relay's own panels do not count as covering it.
    static func visibility(_ windowID: CGWindowID) -> Visibility {
        guard isOnScreen(windowID), let frame = currentFrame(of: windowID), onDisplay(frame) else { return .hidden }
        let own = ProcessInfo.processInfo.processIdentifier
        let above = (CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow, .excludeDesktopElements], windowID) as? [[String: Any]] ?? [])
            .filter { ($0[kCGWindowOwnerPID as String] as? Int32) != own && ($0[kCGWindowAlpha as String] as? Double ?? 1) > 0.1
                // Only ordinary app windows: the Dock and menu bar own invisible full-screen windows.
                && ($0[kCGWindowLayer as String] as? Int ?? 0) == 0 }
            .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
        guard !above.isEmpty else { return .visible }
        // Sample a grid of points; a window with any uncovered point still gets drawn.
        let steps = 16
        for i in 0...steps {
            for j in 0...steps {
                let p = CGPoint(x: frame.minX + frame.width * CGFloat(i) / CGFloat(steps),
                                y: frame.minY + frame.height * CGFloat(j) / CGFloat(steps))
                if !above.contains(where: { $0.insetBy(dx: -0.5, dy: -0.5).contains(p) }) { return .visible }
            }
        }
        return .covered
    }

    /// Mostly on a display. Stage Manager reports a window in its side strip as on screen,
    /// with a thumbnail-sized frame off the display's edge.
    static func onDisplay(_ frame: CGRect) -> Bool {
        guard frame.width > 0, frame.height > 0 else { return false }
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return true }
        let shown = ids.prefix(Int(count)).map { CGDisplayBounds($0).intersection(frame) }.filter { !$0.isNull }
            .reduce(0) { $0 + $1.width * $1.height }
        return shown >= frame.width * frame.height * 0.5
    }

    static func ownerPID(_ windowID: CGWindowID) -> pid_t? {
        (CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]])?.first?[kCGWindowOwnerPID as String] as? pid_t
    }

    static func currentFrame(of windowID: CGWindowID) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]],
              let info = list.first,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary
        else { return nil }
        return CGRect(dictionaryRepresentation: bounds)
    }
}
