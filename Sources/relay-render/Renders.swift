import AppKit
import RelayUI
import SwiftUI

/// Collects renders and the control frames they report.
@MainActor
struct Renders {
    let out: URL
    var written: [String] = []
    var failures: [String] = []
    /// Control frames per render, from `.relayTarget`.
    var frames: [String: [TargetFrame]] = [:]
    var sizes: [String: CGSize] = [:]

    mutating func add<V: View>(_ name: String, scheme: Offscreen.Scheme, size: CGSize? = nil, _ view: V) {
        let box = FrameBox()
        let probed = view.onPreferenceChange(TargetFramesKey.self) { value in
            MainActor.assumeIsolated { box.frames = value }
        }
        do {
            sizes[name] = try Offscreen.write(probed, scheme: scheme, size: size, to: out.appendingPathComponent("\(name).png"))
            written.append(name)
            frames[name] = box.frames
        } catch {
            failures.append("\(name): \(error)")
        }
    }

    func finish() {
        for failure in failures { print("FAILED \(failure)") }
    }
}

@MainActor
final class FrameBox {
    var frames: [TargetFrame] = []
}
