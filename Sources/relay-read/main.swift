// Reads screenshot files through Relay's local pipeline and prints what the model saw.
//
//   swift run relay-read [--model qwen3.5:9b] [--focus "Flight RA 218"] [--ocr] shot1.png shot2.png …
//
// Files are read in order, each against the previous result, as Relay does live.
// With --ocr, each file is first read the fast way, with text recognition at the
// field positions learned from the previous file, and compared with the model.
import AppKit
import Foundation
import RelayCore

var args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    defer { args.removeSubrange(i...i + 1) }
    return args[i + 1]
}
let model = option("--model") ?? LocalReading.defaultModel
let focus = option("--focus") ?? ""
// 1024 px matches what the app sends the local model (ScreenWatcher.jpegForVision).
let maxSide = CGFloat(Double(option("--max") ?? "1024") ?? 1024)
let useOCR = args.contains("--ocr")
args.removeAll { $0 == "--ocr" }

// --replay screen-text.jsonl: rates every line a session's text log recorded, as the
// live pipeline would now, and prints the ones that would be announced.
if let replay = option("--replay") {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let lines = ((try? String(contentsOfFile: replay, encoding: .utf8)) ?? "").split(separator: "\n")
    var announced: [(String, Date)] = []
    var counts: [Importance: Int] = [:]
    let format = DateFormatter()
    format.dateFormat = "HH:mm:ss"
    for line in lines {
        guard let entry = try? decoder.decode(ScreenTextLog.Entry.self, from: Data(line.utf8)), !entry.isBaseline else { continue }
        announced.removeAll { !$0.0.hasPrefix("@") && entry.at.timeIntervalSince($0.1) > ScreenTextLog.repeatAfter }
        for text in entry.added {
            let level = ChangeDetector.lineImportance(text)
            counts[level, default: 0] += 1
            guard level != .normal else { continue }
            let key = ScreenTextLog.announceKey(text)
            if announced.contains(where: { ScreenTextLog.sameAnnouncement($0.0, key) }) { continue }
            announced.append((key, entry.at))
            print("\(format.string(from: entry.at))  \(level.rawValue.padding(toLength: 9, withPad: " ", startingAt: 0))  \(text)")
        }
    }
    print("lines added: \(counts.values.reduce(0, +)); rated important \(counts[.important] ?? 0), action \(counts[.action] ?? 0)")
    exit(0)
}
guard !args.isEmpty else {
    print("usage: relay-read [--model NAME] [--focus TEXT] image…")
    exit(2)
}

func image(_ path: String) -> CGImage? {
    NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
}

func jpeg(_ path: String) -> Data? {
    guard let cg = image(path) else { return nil }
    let scale = min(1, maxSide / CGFloat(max(cg.width, cg.height)))
    let w = Int(CGFloat(cg.width) * scale), h = Int(CGFloat(cg.height) * scale)
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { return nil }
    ctx.interpolationQuality = .high
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
    return ctx.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.75]) }
}

if useOCR {
    let t = Date()
    TextReader.warmUp()
    print(String(format: "text recognition loaded in %.1f s", Date().timeIntervalSince(t)))
}

var previous: Snapshot?
var layout = Layout()
for path in args {
    guard let data = jpeg(path) else { print("✗ cannot read \(path)"); continue }
    var text: [TextBox] = []
    // The app always reads the frame's text first and gives it to the model, numbered.
    if let cg = image(path) { text = (try? TextReader.read(cg)) ?? [] }
    let screen = ScreenTextLog.lines(text)
    if useOCR, let cg = image(path) {
        let t = Date()
        text = (try? TextReader.read(cg)) ?? []
        let ocrTime = Date().timeIntervalSince(t)
        print(String(format: "── %@  fast read %.2f s (%d text boxes)", (path as NSString).lastPathComponent, ocrTime, text.count))
        if layout.isEmpty {
            print("   no field positions yet")
        } else {
            for (key, value) in layout.read(text).sorted(by: { $0.key < $1.key }) {
                let was = layout.slots[key]!.value
                print("   ⚡︎ \(layout.slots[key]!.label): \(value ?? "✗ unreadable")\(value.map { Layout.normalize($0) == Layout.normalize(was) } == false ? "   (was \(was))" : "")")
            }
        }
    }
    let title = focus.isEmpty ? path : "\(path)\nThe person cares most about: \(focus)"
    let started = Date()
    do {
        let body = try LocalReading.requestBody(jpeg: data, windowTitle: title, previous: previous,
                                                screen: screen.map(\.text), model: model)
        let (reply, response) = try await URLSession.shared.data(for: LocalReading.request(body: body))
        let o = try LocalReading.parse(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: reply, model: model)
        print(String(format: "── %@  (%.1f s)", (path as NSString).lastPathComponent, Date().timeIntervalSince(started)))
        if let m = try? JSONSerialization.jsonObject(with: reply) as? [String: Any] {
            let s = { (k: String) in ((m[k] as? Double) ?? 0) / 1e9 }
            print(String(format: "   prompt %d tok %.1f s · output %d tok %.1f s · thinking %d chars",
                         m["prompt_eval_count"] as? Int ?? 0, s("prompt_eval_duration"),
                         m["eval_count"] as? Int ?? 0, s("eval_duration"),
                         ((m["message"] as? [String: Any])?["thinking"] as? String)?.count ?? 0))
        }
        print("   headline: \(o.headline)")
        for f in o.fields { print("   · \(f.label): \(f.value)") }
        for u in o.updates(since: previous, at: Date()) { print("   ▸ [\(u.importance.rawValue)] \(u.title)\(u.detail.isEmpty ? "" : " — " + u.detail)") }
        for e in o.events { print("   ◆ event [\(e.importance.rawValue)] \(e.text)") }
        previous = o.snapshot(at: Date())
        if useOCR {
            var hints: [String: CGRect] = [:]
            for (field, line) in zip(o.fields, o.fieldLines) {
                if let line, line <= screen.count { hints[ChangeDetector.key(field.label)] = screen[line - 1].rect }
            }
            layout = Layout.learn(fields: o.fields, text: text, previous: layout, hints: hints)
            print("   located \(layout.slots.count)/\(o.fields.count) fields: \(layout.slots.values.map(\.label).sorted().joined(separator: ", "))")
        }
    } catch {
        print("✗ \(path): \(error.localizedDescription)")
    }
}
