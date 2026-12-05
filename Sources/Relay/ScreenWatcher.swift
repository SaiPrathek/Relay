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

    /// The frontmost ordinary window on the current Space, ignoring Relay's own panels.
    private static func frontWindow() -> [String: Any]? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let me = ProcessInfo.processInfo.processIdentifier
        return list.first {
            ($0[kCGWindowLayer as String] as? Int) == 0 && ($0[kCGWindowOwnerPID as String] as? Int32) != me
        }
    }

    /// The watched window is in front, so the user can see it change. Apps such as
    /// Chrome draw parts of one window (the tab strip, the toolbar) as separate windows
    /// above it, so windows of the same app in front of it do not count as covering it.
    var isFrontmost: Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let me = ProcessInfo.processInfo.processIdentifier
        let normal = list.filter {
            ($0[kCGWindowLayer as String] as? Int) == 0 && ($0[kCGWindowOwnerPID as String] as? Int32) != me
        }
        guard let mine = normal.first(where: { ($0[kCGWindowNumber as String] as? CGWindowID) == windowID }),
              let pid = mine[kCGWindowOwnerPID as String] as? Int32 else { return false }
        for w in normal {
            if (w[kCGWindowNumber as String] as? CGWindowID) == windowID { return true }
            if (w[kCGWindowOwnerPID as String] as? Int32) != pid { return false }
        }
        return false
    }

    /// The process that owns a window, on any Space.
    static func ownerPID(of windowID: CGWindowID) -> pid_t? {
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]] ?? []
        return list.first?[kCGWindowOwnerPID as String] as? pid_t
    }

    /// The app in front and whether its window fills the screen, for the study log.
    static func frontmostDescription() -> String {
        guard let w = frontWindow() else { return "none" }
        let app = w[kCGWindowOwnerName as String] as? String ?? "?"
        var full = false
        if let dict = w[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: dict) {
            full = NSScreen.screens.contains { abs($0.frame.width - rect.width) < 2 && abs($0.frame.height - rect.height) < 2 }
        }
        return full ? "\(app) (full screen)" : app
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

    /// JPEG with the long side limited to 1568 px, which keeps text legible to Claude.
    func jpegForVision() -> Data? {
        let maxSide: CGFloat = 1568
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
