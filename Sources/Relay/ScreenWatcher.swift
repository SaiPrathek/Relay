import RelayCore
import AppKit
import ScreenCaptureKit

/// A window the user chose to watch. `frame` uses global display coordinates with a
/// top-left origin, as ScreenCaptureKit reports them.
struct WatchTarget: Equatable {
    let windowID: CGWindowID
    let title: String
    let appName: String
    let bundleID: String?
    var frame: CGRect

    var displayName: String { title.isEmpty ? appName : title }

    init(_ window: SCWindow) {
        windowID = window.windowID
        title = window.title ?? ""
        appName = window.owningApplication?.applicationName ?? "Window"
        bundleID = window.owningApplication?.bundleIdentifier
        frame = window.frame
    }

    /// The same rectangle in AppKit screen coordinates (bottom-left origin).
    var appKitFrame: NSRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
    }
}

enum CaptureError: LocalizedError {
    case permission
    case windowGone

    var errorDescription: String? {
        switch self {
        case .permission: "Relay needs Screen Recording permission to read the window."
        case .windowGone: "The watched window was closed."
        }
    }
}

/// Lists the windows Relay can watch. Capture itself is done by WindowStream.
@MainActor
enum ScreenWatcher {
    /// Windows the user can choose from, grouped by app, excluding Relay. Includes
    /// full-screen windows, which live in their own Space and are not "on screen"
    /// from the current Space.
    static func availableWindows() async throws -> [SCWindow] {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        } catch {
            throw CaptureError.permission
        }
        let own = Bundle.main.bundleIdentifier
        let displays = content.displays.map(\.frame)
        return content.windows
            .filter { window in
                guard window.windowLayer == 0, window.frame.width >= 240, window.frame.height >= 160,
                      let app = window.owningApplication, app.bundleIdentifier != own else { return false }
                if window.isOnScreen { return true }
                // Off-screen windows are mostly hidden helpers; keep only titled full-screen ones.
                let fullScreen = displays.contains { abs($0.width - window.frame.width) < 2 && abs($0.height - window.frame.height) < 2 }
                return fullScreen && !(window.title ?? "").isEmpty
            }
            .sorted {
                ($0.owningApplication?.applicationName ?? "", $0.title ?? "")
                    < ($1.owningApplication?.applicationName ?? "", $1.title ?? "")
            }
    }
}

extension CGImage {
    /// A 48×32 grayscale thumbnail used to detect whether anything changed.
    func thumbnail() -> [UInt8] {
        let width = 48, height = 32
        var pixels = [UInt8](repeating: 0, count: width * height)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            context.interpolationQuality = .medium
            context.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return pixels
    }

    /// JPEG for the vision model: the long side is limited to 1568 px for Claude, which
    /// keeps small text legible, and 1024 px for the local model, whose reading time
    /// grows with the number of image tokens.
    func jpegForVision(backend: ReadingBackend = .claude) -> Data? {
        let maxSide: CGFloat = backend == .local ? 1024 : 1568
        let scale = min(1, maxSide / CGFloat(max(width, height)))
        let w = Int(CGFloat(width) * scale), h = Int(CGFloat(height) * scale)
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(self, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let scaled = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: scaled).representation(using: .jpeg, properties: [.compressionFactor: 0.75])
    }
}
