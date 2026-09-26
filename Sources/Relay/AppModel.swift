import AppKit
import RelayCore
import ScreenCaptureKit

/// Something the user needs to know or fix, shown under the control bar.
struct Problem: Equatable {
    enum Fix: Equatable { case screenPermission, cameraPermission, settings, chooseWindow }
    var message: String
    var fix: Fix?
}

/// What Stop shows: the session that was just saved.
struct SessionSummary: Identifiable {
    var id: String { info.id }
    var info: SessionInfo
    var updates: [RelayUpdate]
}

/// Runs the reading pipeline for the watched window:
///
///   window stream (changed frames only) → FrameTrigger (settle, noise, heartbeat)
///   → text recognition of known fields (~0.1 s) or the vision model (~12 s)
///   → SnapshotStore (stable, committed history) → updates, views and the session files.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var target: WatchTarget?
    @Published private(set) var timeline = Timeline()
    @Published private(set) var store = SnapshotStore()
    @Published private(set) var attention = Attention()
    @Published private(set) var recap: Recap?
    /// The vision model is reading.
    @Published private(set) var reading = false
    @Published private(set) var lastReadAt: Date?
    /// When the watched window's pixels last changed (published at most once a second).
    @Published private(set) var lastScreenChangeAt: Date?
    @Published private(set) var lastReadSource: ReadSource?
    @Published private(set) var lastTextDuration: TimeInterval?
    @Published private(set) var fieldsLocated = 0
    @Published private(set) var cameraFacing: Bool?
    /// Lines of text now on the watched window, for Focus suggestions (updated at most once a second).
    @Published private(set) var screenLines: [String] = []
    private var screenLinesAt = Date.distantPast
    @Published var problem: Problem?
    /// What caused the current (or last) switch, shown to the user.
    @Published private(set) var switchCause: SwitchCause?
    /// When the window was chosen: standby until tracking starts.
    @Published private(set) var watchingSince: Date?
    /// Optional hint for the model, e.g. "Flight RA 218" or "ACME above $185".
    @Published var focus = ""

    let settings = Settings()
    let study = StudyLog()
    let sessions = SessionStore()

    /// The AppDelegate shows or hides the monitoring view, recap and summary in response.
    var onMonitoringChanged: ((Bool) -> Void)?
    var onRecapChanged: ((Recap?) -> Void)?
    var onTargetFrameChanged: (() -> Void)?
    /// The watched window moved to another Space or was hidden (false), or came back.
    var onTargetVisibilityChanged: ((Bool) -> Void)?
    private var targetOnScreen = true
    var onSessionEnded: ((SessionSummary) -> Void)?

    private let camera = CameraPresence()
    private let notifier = Notifier()
    private var presence = PresenceSmoother()
    private var recapShownAt: Date?

    private var stream: WindowStream?
    private var ticker: Task<Void, Never>?
    private var trigger = FrameTrigger()
    private var layout = Layout()
    private var gate = ChangeGate(refreshInterval: .infinity)
    private var latest: WindowStream.Frame?
    private var textBusy = false
    private var textWanted = false
    private var confirmAt: Date?
    private var textFailures = 0
    private var lastFrameCheck = Date.distantPast
    private var streamRestarts = 0
    private var framesChanged = 0
    private var loggedSettles = 0
    /// Changed frames since the last switch, to check the window keeps drawing while covered.
    private var framesSinceSwitch = 0
    private var lastSwitchAt = Date()
    /// Every changed frame's text, so nothing shown briefly is missed (see ScreenTextLog).
    private var textLog = ScreenTextLog()
    private let lineQueue = DispatchQueue(label: "edu.cse518.relay.lines", qos: .userInitiated)
    private var linesPending = 0
    private var linesSkipped = 0
    /// Bumped whenever a session starts or ends. Work started for an older session
    /// (a model reading, a text read, a queued frame) is dropped when it finishes.
    private var generation = 0
    private var modelTask: Task<Void, Never>?
    /// The page changed a lot, so field positions are unreliable until the model re-learns them.
    private var layoutStale = false
    /// Consecutive failed text reads per field; a field that keeps failing is dropped.
    private var slotFailures: [String: Int] = [:]
    private var goodFrames = 0
    private var streamRate = 2.0
    private var apiKey: String?

    /// A window is chosen (standby or tracking).
    var isRecording: Bool { target != nil }
    /// Tracking has started and the session is being saved.
    var isTracking: Bool { target != nil && timeline.isTracking }
    var monitoring: Bool { attention.monitoring }

    init() {
        camera.onReading = { [weak self] present in
            Task { @MainActor in self?.cameraReading(present) }
        }
        camera.onFailure = { [weak self] message in
            Task { @MainActor in self?.problem = Problem(message: message, fix: .cameraPermission) }
        }
        // Text recognition takes several seconds to load the first time.
        Task.detached(priority: .utility) { TextReader.warmUp() }
    }

    // MARK: Recording

    /// Starts watching a window in standby: everything is read, but only the last thirty
    /// seconds are kept, in memory. Start (or the first Step away) begins tracking and
    /// keeps those thirty seconds. A session already tracking is saved first.
    func watch(_ window: SCWindow) {
        if isRecording { stop() }
        generation += 1
        target = WatchTarget(window)
        let now = Date()
        timeline.reset()
        watchingSince = now
        switchCause = nil
        store = SnapshotStore(requiredReads: settings.requiredReads)
        textLog.reset()
        linesSkipped = 0
        layout = Layout()
        layoutStale = false
        slotFailures = [:]
        screenLines = []
        apiKey = settings.apiKey()
        fieldsLocated = 0
        trigger = FrameTrigger(config: settings.triggerConfig)
        gate.reset()
        latest = nil
        lastReadAt = nil
        lastScreenChangeAt = nil
        lastReadSource = nil
        problem = nil
        study.log("watch", target!.appName)
        startStream(window)
        if attention.mode == .camera { startCamera() }
    }

    /// Begins tracking: starts the saved session and keeps what the rolling buffer holds
    /// (the thirty seconds before now), marked as recovered.
    func startTracking() {
        guard let target, !timeline.isTracking else { return }
        let now = Date()
        timeline.startTracking(at: now)
        sessions.begin(app: target.appName, window: target.displayName, participant: study.participant,
                       condition: study.condition, settings: settings.summary)
        let recovered = timeline.updates.filter { $0.beforeTracking == true }
        if let snapshot = timeline.snapshot { sessions.record(snapshot) }
        for update in recovered { sessions.record(update) }
        study.log("tracking-start", "mode=\(attention.mode.rawValue); session=\(sessions.current?.id ?? ""); recovered=\(recovered.count)")
    }

    /// Stop on the bar: ends and saves the session, then shows its summary. In standby
    /// nothing was saved, so it just stops watching.
    func stop() {
        let info = endSession()
        if let info { onSessionEnded?(SessionSummary(info: info, updates: timeline.updates)) }
        timeline.reset()
        store.reset()
    }

    /// Ends the session without a summary, e.g. when quitting.
    func stopWatching() {
        endSession()
        timeline.reset()
        store.reset()
    }

    @discardableResult
    private func endSession() -> SessionInfo? {
        guard target != nil else { return nil }
        generation += 1
        modelTask?.cancel()
        modelTask = nil
        if monitoring { onMonitoringChanged?(false) }
        camera.stop()
        cameraFacing = nil
        presence.reset()
        attention.reset()
        setRecap(nil)
        stream?.stop()
        stream = nil
        ticker?.cancel()
        ticker = nil
        latest = nil
        reading = false
        let tracked = timeline.isTracking
        timeline.stopTracking(at: Date())
        let info = tracked ? sessions.end() : nil
        study.log(tracked ? "tracking-stop" : "standby-stop", "session=\(info?.id ?? ""); changes=\(info?.changeCount ?? 0)")
        target = nil
        watchingSince = nil
        switchCause = nil
        return info
    }

    /// A new focus changes what matters: read the window again soon.
    func focusChanged() {
        if isRecording { trigger.requestModel(.check) }
    }

    func toggleBookmark(id: UUID) {
        if let update = timeline.updates.first(where: { $0.id == id }) { toggleBookmark(update) }
    }

    func toggleBookmark(_ update: RelayUpdate) {
        sessions.toggleBookmark(update.id)
        study.log("bookmark", update.title)
    }

    // MARK: Stream

    private func startStream(_ window: SCWindow) {
        let stream = WindowStream()
        // Frames and errors from a stream that has since been replaced are ignored.
        stream.onFrame = { [weak self, weak stream] frame in
            Task { @MainActor in
                guard let self, let stream, self.stream === stream else { return }
                self.received(frame)
            }
        }
        stream.onStop = { [weak self, weak stream] error in
            Task { @MainActor in
                guard let self, let stream, self.stream === stream else { return }
                self.streamStopped(error)
            }
        }
        self.stream = stream
        goodFrames = 0
        Task {
            do {
                streamRate = settings.sampleRate
                try await stream.start(window: window, fps: settings.sampleRate)
            } catch {
                guard self.stream === stream else { return }
                streamStopped(error)
            }
        }
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func received(_ frame: WindowStream.Frame) {
        guard target != nil else { return }
        latest = frame
        // A stream counts as recovered only once it keeps delivering frames.
        goodFrames += 1
        if goodFrames == 10 { streamRestarts = 0 }
        if lastScreenChangeAt.map({ frame.at.timeIntervalSince($0) >= 1 }) ?? true { lastScreenChangeAt = frame.at }
        framesChanged += 1
        framesSinceSwitch += 1
        trigger.frameChanged(dirty: frame.dirty, resized: frame.resized, now: frame.at)
        readLines(frame)
        if frame.resized, let size = target.flatMap({ WatchTarget.currentFrame(of: $0.windowID) })?.size {
            stream?.update(size: size, fps: settings.sampleRate)
        }
    }

    private func streamStopped(_ error: Error) {
        guard let target else { return }
        Diagnostics.log("stream stopped: \(error.localizedDescription)")
        if WatchTarget.currentFrame(of: target.windowID) == nil {
            let summaryInfo = endSession()
            problem = Problem(message: "The watched window was closed. Its session was saved; choose another window.",
                              fix: .chooseWindow)
            if let summaryInfo { onSessionEnded?(SessionSummary(info: summaryInfo, updates: timeline.updates)) }
            timeline.reset()
            return
        }
        guard streamRestarts < 3 else {
            problem = Problem(message: "Relay lost access to the window: \(error.localizedDescription)", fix: .screenPermission)
            return
        }
        streamRestarts += 1
        let failed = stream
        Task {
            try? await Task.sleep(for: .seconds(Double(streamRestarts)))
            guard self.stream === failed, self.target?.windowID == target.windowID,
                  let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false),
                  let window = content.windows.first(where: { $0.windowID == target.windowID }) else { return }
            stream?.stop()
            startStream(window)
        }
    }

    // MARK: Pipeline

    private func tick() {
        guard let target else { return }
        let now = Date()
        if now.timeIntervalSince(lastFrameCheck) >= 1 {
            lastFrameCheck = now
            if let frame = WatchTarget.currentFrame(of: target.windowID), frame != target.frame {
                self.target?.frame = frame
                onTargetFrameChanged?()
            }
            let visible = WatchTarget.isOnScreen(target.windowID)
            if visible != targetOnScreen {
                targetOnScreen = visible
                onTargetVisibilityChanged?(visible)
            }
            if trigger.config != settings.triggerConfig { trigger.config = settings.triggerConfig }
            // A new sample rate applies to the running stream, not only the next session.
            if settings.sampleRate != streamRate, let size = WatchTarget.currentFrame(of: target.windowID)?.size {
                streamRate = settings.sampleRate
                stream?.update(size: size, fps: streamRate)
            }
            let reads = max(1, settings.requiredReads)
            if store.requiredReads != reads { store.requiredReads = reads }
        }
        let read = trigger.poll(now: now)
        if read?.text == true || (confirmAt.map { now >= $0 } ?? false) {
            confirmAt = nil
            if textBusy { textWanted = true } else { Task { await readText() } }
        }
        if trigger.settled != loggedSettles {
            loggedSettles = trigger.settled
            if let reason = trigger.lastSettleReason, reason == .layout {
                // Scrolled or navigated: the slots may now sit over different lines.
                layoutStale = true
                Diagnostics.log("trigger \(reason.rawValue): \(trigger.lastSettle)")
            }
        }
        if let reason = read?.model, !reading, latest != nil {
            // Claimed here, so the next tick cannot start a second reading.
            let previous = trigger.modelStarted(now: now)
            reading = true
            modelTask = Task { await readModel(reason, previousModelAt: previous) }
        }
    }

    /// Reads the text of every changed frame, in order, into the text log. Text
    /// recognition takes about 0.2 s, so at 2 frames a second the queue stays short.
    private func readLines(_ frame: WindowStream.Frame) {
        guard linesPending < 20 else {
            linesSkipped += 1
            return
        }
        linesPending += 1
        // Frames waiting in the queue would hold the stream's few buffers, so copy them.
        let queued = linesPending > 2 ? frame.copied() : frame
        let gen = generation
        lineQueue.async { [weak self] in
            let boxes = queued.map { try? TextReader.read($0.buffer) } ?? nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.linesRead(boxes, at: frame.at, generation: gen) }
            }
        }
    }

    private func linesRead(_ boxes: [TextBox]?, at date: Date, generation gen: Int) {
        linesPending -= 1
        guard let boxes, target != nil, gen == generation else { return }
        let skipped = linesSkipped
        linesSkipped = 0
        if skipped > 0 { Diagnostics.log("text log: \(skipped) frames skipped because the queue was full") }
        guard let entry = textLog.ingest(boxes, at: date, skipped: skipped) else { return }
        if date.timeIntervalSince(screenLinesAt) >= 1 {
            screenLinesAt = date
            screenLines = textLog.visibleText.sorted()
        }
        sessions.record(entry)
        let updates = textLog.updates(for: entry)
        for update in updates {
            timeline.record(update, now: Date())
            sessions.record(update)
            study.log("update-detected", "\(update.importance.rawValue): \(update.title) [line]")
            notifyIfAway(update)
        }
        // The model reads everything that appeared; urgent lines are read at once.
        // Ticking counters are logged but do not wake it.
        if !entry.added.isEmpty, !entry.isBaseline { trigger.requestModel(updates.isEmpty ? .content : .check) }
    }

    /// Re-reads the known fields with on-device text recognition.
    private func readText() async {
        guard !layout.isEmpty, !layoutStale, let frame = latest, !textBusy else { return }
        textBusy = true
        let gen = generation
        let started = Date()
        let boxes = await Task.detached(priority: .userInitiated) { () -> [TextBox]? in
            try? TextReader.read(frame.buffer)
        }.value
        textBusy = false
        guard target != nil, gen == generation, !layoutStale else { return }
        lastTextDuration = Date().timeIntervalSince(started)
        // A newer model reading has already been committed; this frame is older news.
        if let current = store.current, current.source == .model, frame.at < current.at { return }
        if let boxes {
            let values = layout.read(boxes)
            let result = store.ingestText(values, at: frame.at)
            for (key, value) in values {
                slotFailures[key] = value == nil ? (slotFailures[key] ?? 0) + 1 : 0
            }
            // A field that keeps failing has moved: stop re-reading it, and ask the model once.
            let lost = slotFailures.filter { $0.value >= 3 }.map(\.key)
            if !lost.isEmpty {
                for key in lost { layout.remove(key); slotFailures[key] = nil }
                fieldsLocated = layout.slots.count
                trigger.setRegions(layout.regions)
                trigger.requestModel(.check)
            }
            textFailures = result.failed.isEmpty ? 0 : textFailures + 1
            // Read again once at least one more frame could have arrived. The stream only
            // delivers changed frames, so if none came the screen was still: stable.
            if result.pending { confirmAt = Date().addingTimeInterval(max(0.25, 1.2 / max(settings.sampleRate, 0.1))) }
            if let commit = result.commit {
                publish(commit)
                // The model confirms important changes at once. Routine ones (a price
                // ticking) wait for the ordinary rate limit, or the model would never rest.
                let important = commit.updates.contains { $0.importance != .normal }
                trigger.requestModel(important ? .check : .content)
                Diagnostics.log(String(format: "text read committed in %.2f s: %@", lastTextDuration ?? 0,
                                       commit.updates.map(\.title).joined(separator: "; ")))
            }
        }
        if textWanted {
            textWanted = false
            await readText()
        }
    }

    /// Reads the whole window with the vision model and re-learns where the fields are.
    private func readModel(_ reason: FrameTrigger.ModelReason, previousModelAt: Date?) async {
        let gen = generation
        // Only this session's reading may clear the flag; a stopped session's late
        // reading must not let a second one start alongside the new session's.
        defer { if gen == generation { reading = false } }
        guard let frame = latest, let target else { return }
        if apiKey == nil { apiKey = settings.apiKey() }
        if settings.backend == .claude, apiKey == nil {
            problem = Problem(message: "Add your Anthropic API key in Settings, or switch reading to this Mac.", fix: .settings)
            return
        }
        let at = frame.at
        let backend = settings.backend
        // Image work happens off the main thread, and the frame's buffer is released early.
        guard let prepared = await Task.detached(priority: .userInitiated, operation: { () -> (CGImage, [UInt8], Data)? in
            guard let image = frame.image(), let jpeg = image.jpegForVision(backend: backend) else { return nil }
            return (image, image.thumbnail(), jpeg)
        }).value, gen == generation else { return }
        let (image, thumbnail, jpeg) = prepared
        // Heartbeats and background changes are skipped when the window looks the same,
        // unless text appeared that the model has not seen yet (it may already be gone).
        let recent = textLog.unreadLines()
        if reason == .heartbeat || reason == .content, recent.isEmpty, !gate.shouldSend(thumbnail, now: at) {
            trigger.modelSkipped(previous: previousModelAt)
            return
        }
        let started = Date()
        let changedFrames = framesChanged
        framesChanged = 0
        // The same frame's text, numbered in the prompt so the model copies values exactly
        // and says where each one is.
        let text = await Task.detached(priority: .userInitiated) { (try? TextReader.read(image)) ?? [] }.value
        let screen = ScreenTextLog.lines(text)
        do {
            let observation = try await ScreenReader.observe(
                jpeg: jpeg, windowTitle: target.displayName, focus: focus, previous: store.current,
                recent: ScreenReading.recentLines(recent), screen: screen.map(\.text),
                backend: backend, model: settings.activeModel, apiKey: apiKey)
            guard gen == generation, !Task.isCancelled else { return }
            gate.markSent(thumbnail, now: at)
            if let last = recent.last { textLog.markRead(through: last.at) }
            let first = store.current == nil
            var commit = store.commitModel(observation.snapshot(at: at), described: observation.changes,
                                           onScreen: screen.map(\.text))
            if first {
                // The first reading describes what was already there; it is not news.
                commit.updates = commit.updates.map { var u = $0; u.importance = .normal; return u }
                textLog.closeBaseline()
            }
            // Lines the model says came and went and matter, unless already reported.
            if !first {
                for event in observation.events where event.importance != .normal && textLog.announce(event.text, at: at) {
                    commit.updates.append(RelayUpdate(at: at, title: TextSimilarity.strippingTimestamp(event.text),
                                                      detail: "Seen by the model", importance: event.importance))
                }
            }
            publish(commit)
            // Locate the fields as they appeared in this frame, for fast text reads, starting
            // from the screen line the model named for each.
            var hints: [String: CGRect] = [:]
            for (field, line) in zip(commit.current.fields, observation.fieldLines) {
                if let line, line <= screen.count { hints[ChangeDetector.key(field.label)] = screen[line - 1].rect }
            }
            layout = Layout.learn(fields: commit.current.fields, text: text, previous: layout, hints: hints)
            layoutStale = false
            slotFailures = [:]
            fieldsLocated = layout.slots.count
            trigger.setRegions(layout.regions)
            textFailures = 0
            Diagnostics.log(String(format: "model read (%@) %.1f s, %d/%d fields located, %d changed frames since last",
                                   reason.rawValue, Date().timeIntervalSince(started), layout.slots.count,
                                   observation.fields.count, changedFrames))
            if problem?.fix != .cameraPermission, problem?.fix != .chooseWindow { problem = nil }
        } catch {
            guard gen == generation, !Task.isCancelled else { return }
            var fix: Problem.Fix?
            switch error as? ScreenReadingError {
            case let .http(status, _)?: fix = status == 401 ? .settings : nil
            case .localModelMissing?, .localUnavailable?: fix = .settings
            default: break
            }
            problem = Problem(message: error.localizedDescription, fix: fix)
        }
    }

    private func publish(_ commit: SnapshotStore.Commit) {
        timeline.setSnapshot(commit.current)
        sessions.record(commit.current)
        lastReadAt = Date()
        lastReadSource = commit.current.source
        for update in commit.updates {
            timeline.record(update, now: Date())
            sessions.record(update)
            study.log("update-detected", "\(update.importance.rawValue): \(update.title) [\(commit.current.source.rawValue)]")
            notifyIfAway(update)
        }
    }

    /// An urgent change while the user is away gets a notification (Settings › Large view).
    private func notifyIfAway(_ update: RelayUpdate) {
        guard monitoring, let level = settings.notifyLevel, update.importance.rank >= level.rank,
              update.importance != .normal, let target else { return }
        notifier.post(update, window: target.displayName)
        study.log("notified", update.title)
    }

    // MARK: Switching

    /// Step away / I'm back (`cause` .button) or Option+Shift+R (.hotkey). Stepping away
    /// from standby starts tracking.
    func toggleMonitoring(cause: SwitchCause = .button) {
        guard isRecording else {
            problem = Problem(message: "Choose a window to watch first.", fix: .chooseWindow)
            return
        }
        if !monitoring, !timeline.isTracking { startTracking() }
        var a = attention
        let change = a.toggle(now: Date())
        attention = a
        if a.override { study.log("override", a.monitoring ? "to monitoring" : "to detailed") }
        apply(change, cause: cause)
    }

    /// "I'm still here" after the camera switched by mistake: switches back, pauses the
    /// camera until the user resumes it, and logs the false switch.
    func stillHere() {
        guard monitoring, switchCause == .camera else { return }
        study.log("false-switch", "participant", source: "participant")
        toggleMonitoring(cause: .button)
    }

    func setMode(_ mode: SwitchMode) {
        guard mode != attention.mode else { return }
        attention.setMode(mode)
        study.log("mode", mode.rawValue)
        presence.reset()
        if mode == .camera, isRecording { startCamera() } else { camera.stop(); cameraFacing = nil }
    }

    func resumeAutomatic() {
        attention.resumeAutomatic()
        study.log("resume-automatic")
    }

    func dismissRecap() {
        if let shown = recapShownAt {
            study.log("recap-dismissed", String(format: "visible=%.1fs", Date().timeIntervalSince(shown)))
        }
        setRecap(nil)
    }

    private func startCamera() {
        Task {
            let granted = await CameraPresence.requestAccess()
            // The user may have stopped or switched to Manual while the prompt was open.
            guard isRecording, attention.mode == .camera else { return }
            guard granted else {
                problem = Problem(message: "Camera access is off. Allow Relay in Privacy & Security, or use Manual.",
                                  fix: .cameraPermission)
                attention.setMode(.manual)
                return
            }
            do {
                try camera.start()
            } catch {
                problem = Problem(message: error.localizedDescription, fix: .cameraPermission)
                attention.setMode(.manual)
            }
        }
    }

    private func cameraReading(_ raw: Bool?) {
        guard isRecording, attention.mode == .camera else { return }
        let now = Date()
        let present = presence.add(raw, now: now)
        if present != cameraFacing {
            cameraFacing = present
            // Detector output, for comparing against the researcher's physical marks.
            study.log("camera", present.map { $0 ? "present" : "away" } ?? "uncertain")
        }
        var a = attention
        let change = a.signal(present: present, now: now)
        if a != attention { attention = a }
        if let change {
            if case .leftScreen = change, !timeline.isTracking { startTracking() }
            apply(change, cause: .camera)
        }
    }

    private func apply(_ change: AttentionChange, cause: SwitchCause) {
        let now = Date()
        let phase: String
        if case .leftScreen = change { phase = "here" } else { phase = "away" }
        Diagnostics.log(String(format: "%@ for %.0f s: %d changed frames%@", phase, now.timeIntervalSince(lastSwitchAt),
                               framesSinceSwitch, settings.keepWindowLive ? "" : " (window fully covered)"))
        framesSinceSwitch = 0
        lastSwitchAt = now
        switchCause = cause
        switch change {
        case .leftScreen:
            setRecap(nil)
            onMonitoringChanged?(true)
            study.log("monitor-on", cause.rawValue)
        case let .returned(awayAt, at):
            onMonitoringChanged?(false)
            let recap = Recap(updates: timeline.updates, awayAt: awayAt, returnedAt: at)
            study.log("monitor-off", "\(cause.rawValue); away=\(Int(at.timeIntervalSince(awayAt)))s")
            study.log("recap-shown", "total=\(recap.total); shown=\(recap.during.count)")
            setRecap(recap)
        }
    }

    private func setRecap(_ recap: Recap?) {
        self.recap = recap
        recapShownAt = recap == nil ? nil : Date()
        onRecapChanged?(recap)
        // A recap with nothing to say closes itself, unless a reading may still add to it.
        if let recap, recap.total == 0 {
            let shown = recapShownAt
            Task {
                try? await Task.sleep(for: .seconds(6))
                guard self.recapShownAt == shown, !self.reading,
                      Recap(updates: self.timeline.updates, awayAt: recap.awayAt, returnedAt: recap.returnedAt).total == 0
                else { return }
                self.dismissRecap()
            }
        }
    }
}
