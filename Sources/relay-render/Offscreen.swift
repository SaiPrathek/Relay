import AppKit
import SwiftUI

/// Draws a SwiftUI view to a PNG without showing it: the view is hosted in a
/// borderless window that is never ordered front and drawn with `cacheDisplay`.
/// No screen capture is involved, so no permission is needed.
@MainActor
enum Offscreen {
    final class RenderWindow: NSWindow {
        // Controls draw with the active accent instead of the grey inactive look.
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
    }

    enum Scheme: String, CaseIterable {
        case light, dark
        var appearance: NSAppearance { NSAppearance(named: self == .light ? .aqua : .darkAqua)! }
        var colorScheme: ColorScheme { self == .light ? .light : .dark }
    }

    /// Renders `view` at its fitting size (or `size`) at 2x and writes a PNG.
    @discardableResult
    static func write<V: View>(_ view: V, scheme: Scheme, size: CGSize? = nil, to url: URL) throws -> CGSize {
        let root = view.environment(\.colorScheme, scheme.colorScheme)
            .environment(\.controlActiveState, .key)
            .background(Color(nsColor: .windowBackgroundColor))
        let host = NSHostingView(rootView: root)
        host.appearance = scheme.appearance
        let fitting = size ?? host.fittingSize
        host.frame = CGRect(origin: .zero, size: fitting)
        let window = RenderWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = scheme.appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        host.layoutSubtreeIfNeeded()
        let bounds = host.bounds
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2), pixelsHigh: Int(bounds.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { throw CocoaError(.fileWriteUnknown) }
        rep.size = bounds.size
        scheme.appearance.performAsCurrentDrawingAppearance {
            host.cacheDisplay(in: bounds, to: rep)
        }
        guard let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: url)
        window.contentView = nil
        return bounds.size
    }
}
