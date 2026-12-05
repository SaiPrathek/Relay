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
    @Published var problem: Problem?
    /// Alert rules and the changes the user has not seen yet (the toolbar badge).
    @Published private(set) var alerts = AlertPolicy()
    /// The change the large view flashes, and when it arrived.
    @Published private(set) var flash: (id: UUID, at: Date)?
    /// Optional hint for the model, e.g. "Flight RA 218" or "ACME above $185".
    @Published var focus = ""

    let settings = Settings()
    let study = StudyLog()
    let sessions = SessionStore()

    /// The AppDelegate shows or hides the monitoring view, recap and summary in response.
    var onMonitoringChanged: ((Bool) -> Void)?
    var onRecapChanged: ((Recap?) -> Void)?
    var onTargetFrameChanged: (() -> Void)?
    var onSessionEnded: ((SessionSummary) -> Void)?
    var onAlert: ((RelayUpdate, AlertDecision) -> Void)?
    /// The user saw the changes: the AppDelegate takes the alert down.
    var onAlertsSeen: (() -> Void)?

    private let camera = CameraPresence()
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

    var isRecording: Bool { target != nil }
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

    /// Starts recording a window. A session already recording is saved first.
    func watch(_ window: SCWindow) {
        if isRecording { stop() }
        target = WatchTarget(window)
        let now = Date()
        timeline.reset()
        timeline.startTracking(at: now)
        store = SnapshotStore(requiredReads: settings.requiredReads)
        textLog.reset()
        linesSkipped = 0
        layout = Layout()
        fieldsLocated = 0
        trigger = FrameTrigger(config: settings.triggerConfig)
        gate.reset()
        latest = nil
        lastReadAt = nil
        lastScreenChangeAt = nil
        lastReadSource = nil
        problem = nil
        alerts.reset()
        flash = nil
        sessions.begin(app: target!.appName, window: target!.displayName, participant: study.participant,
                       condition: study.condition, settings: settings.summary)
        study.log("watch", target!.appName)
        study.log("tracking-start", "mode=\(attention.mode.rawValue); session=\(sessions.current?.id ?? "")")
        startStream(window)
        if attention.mode == .camera { startCamera() }
    }

    /// Stop on the bar: ends and saves the session, then shows its summary.
    func stop() {
        guard let info = endSession() else { return }
        onSessionEnded?(SessionSummary(info: info, updates: timeline.updates))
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
        if monitoring { onMonitoringChanged?(false) }
        camera.stop()
        simulationTimer?.invalidate()
        simulationTimer = nil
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
        timeline.stopTracking(at: Date())
        let info = sessions.end()
        study.log("tracking-stop", "session=\(info?.id ?? ""); changes=\(info?.changeCount ?? 0)")
        target = nil
        return info
    }

    func toggleBookmark(_ update: RelayUpdate) {
        sessions.toggleBookmark(update.id)
        study.log("bookmark", update.title)
    }

    // MARK: Stream

    private func startStream(_ window: SCWindow) {
        let stream = WindowStream()
        stream.onFrame = { [weak self] frame in
            Task { @MainActor in self?.received(frame) }
        }
        stream.onStop = { [weak self] error in
            Task { @MainActor in self?.streamStopped(error) }
        }
        self.stream = stream
        Task {
            do {
                try await stream.start(window: window, fps: settings.sampleRate)
                streamRestarts = 0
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
        Task {
            try? await Task.sleep(for: .seconds(Double(streamRestarts)))
            guard self.target?.windowID == target.windowID,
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
            if trigger.config != settings.triggerConfig { trigger.config = settings.triggerConfig }
            store.requiredReads = max(1, settings.requiredReads)
            if alerts.unseen > 0, !monitoring, target.isFrontmost { markAlertsSeen("window") }
        }
        let read = trigger.poll(now: now)
        if read?.text == true || (confirmAt.map { now >= $0 } ?? false) {
            confirmAt = nil
            if textBusy { textWanted = true } else { Task { await readText() } }
        }
        if trigger.settled != loggedSettles {
            loggedSettles = trigger.settled
            if let reason = trigger.lastSettleReason, reason == .layout {
                Diagnostics.log("trigger \(reason.rawValue): \(trigger.lastSettle)")
            }
        }
        if let reason = read?.model, !reading, latest != nil {
            // Claimed here, so the next tick cannot start a second reading.
            trigger.modelStarted(now: now)
            reading = true
            Task { await readModel(reason) }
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
        let copy = linesPending > 2 ? frame.image() : nil
        let windowID = target?.windowID
        lineQueue.async { [weak self] in
            let boxes = (copy ?? frame.image()).flatMap { try? TextReader.read($0) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.linesRead(boxes, at: frame.at, windowID: windowID) }
            }
        }
    }

    private func linesRead(_ boxes: [TextBox]?, at date: Date, windowID: CGWindowID?) {
        linesPending -= 1
        guard let boxes, target != nil, target?.windowID == windowID else { return }
        let skipped = linesSkipped
        linesSkipped = 0
        if skipped > 0 { Diagnostics.log("text log: \(skipped) frames skipped because the queue was full") }
        guard let entry = textLog.ingest(boxes, at: date, skipped: skipped) else { return }
        sessions.record(entry)
        let updates = textLog.updates(for: entry).map { FocusFilter.applies($0, focus: focus) }
        for update in updates {
            timeline.record(update, now: Date())
            sessions.record(update)
            study.log("update-detected", "\(update.importance.rawValue): \(update.title) [line]")
            alertIfNeeded(update)
        }
        // The model reads everything that appeared; urgent lines are read at once.
        if !entry.added.isEmpty { trigger.requestModel(updates.isEmpty ? .content : .check) }
    }

    /// Re-reads the known fields with on-device text recognition.
    private func readText() async {
        guard !layout.isEmpty, let frame = latest, !textBusy else { return }
        textBusy = true
        let started = Date()
        let boxes = await Task.detached(priority: .userInitiated) { () -> [TextBox]? in
            guard let image = frame.image() else { return nil }
            return try? TextReader.read(image)
        }.value
        textBusy = false
        guard target != nil else { return }
        lastTextDuration = Date().timeIntervalSince(started)
        if let boxes {
            let result = store.ingestText(layout.read(boxes), at: frame.at)
            if result.failed.isEmpty {
                textFailures = 0
            } else {
                textFailures += 1
                // A field that repeatedly cannot be read has probably moved.
                if textFailures >= 3 {
                    trigger.requestModel(.check)
                    textFailures = 0
                }
            }
            // Read again shortly; the change counts only if the next read agrees.
            if result.pending { confirmAt = Date().addingTimeInterval(0.25) }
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
    private func readModel(_ reason: FrameTrigger.ModelReason) async {
        defer { reading = false }
        guard let frame = latest, let target else { return }
        let apiKey = settings.apiKey()
        if settings.backend == .claude, apiKey == nil {
            problem = Problem(message: "Add your Anthropic API key in Settings, or switch reading to this Mac.", fix: .settings)
            return
        }
        guard let image = frame.image() else { return }
        let thumbnail = image.thumbnail()
        // Heartbeats and background changes are skipped when the window looks the same.
        // Unless text appeared that the model has not seen yet, which may already be gone.
        let recent = textLog.unreadLines()
        if reason == .heartbeat || reason == .content, recent.isEmpty, !gate.shouldSend(thumbnail, now: frame.at) { return }
        guard let jpeg = image.jpegForVision() else { return }
        let started = Date()
        let changedFrames = framesChanged
        framesChanged = 0
        async let located = Task.detached(priority: .utility) { try? TextReader.read(image) }.value
        do {
            let observation = try await ScreenReader.observe(
                jpeg: jpeg, windowTitle: target.displayName, focus: focus, previous: store.current,
                recent: ScreenReading.recentLines(recent), backend: settings.backend, model: settings.activeModel, apiKey: apiKey)
            let text = await located ?? []
            guard self.target?.windowID == target.windowID else { return }
            gate.markSent(thumbnail, now: frame.at)
            if let last = recent.last { textLog.markRead(through: last.at) }
            let commit = store.commitModel(observation.snapshot(at: frame.at), described: observation.changes)
            publish(commit)
            // Locate the fields as they appeared in this frame, for fast text reads.
            layout = Layout.learn(fields: observation.fields, text: text)
            fieldsLocated = layout.slots.count
            trigger.setRegions(layout.regions)
            textFailures = 0
            Diagnostics.log(String(format: "model read (%@) %.1f s, %d/%d fields located, %d changed frames since last",
                                   reason.rawValue, Date().timeIntervalSince(started), layout.slots.count,
                                   observation.fields.count, changedFrames))
            if problem?.fix != .cameraPermission, problem?.fix != .chooseWindow { problem = nil }
        } catch {
            _ = await located
            var needsSettings = false
            switch error as? ScreenReadingError {
            case let .http(status, _)?: needsSettings = status == 401
            case .localModelMissing?: needsSettings = true
            default: break
            }
            problem = Problem(message: error.localizedDescription, fix: needsSettings ? .settings : nil)
        }
    }

    private func publish(_ commit: SnapshotStore.Commit) {
        let previous = timeline.snapshot
        timeline.setSnapshot(commit.current)
        sessions.record(commit.current)
        lastReadAt = Date()
        lastReadSource = commit.current.source
        for update in commit.updates {
            timeline.record(update, now: Date())
            sessions.record(update)
            study.log("update-detected", "\(update.importance.rawValue): \(update.title) [\(commit.current.source.rawValue)]")
            alertIfNeeded(update)
        }
        // A threshold the user set in Focus ("Bitcoin above $44,250") turns a routine
        // price tick into a needs-action change.
        if let threshold = Threshold.parse(focus),
           let crossing = threshold.check(previous: previous, current: commit.current, at: Date()) {
            timeline.record(crossing, now: Date())
            sessions.record(crossing)
            study.log("update-detected", "action: \(crossing.title) [threshold]")
            alertIfNeeded(crossing)
        }
    }

    // MARK: Alerts

    /// Decides whether a new change interrupts the user (see AlertPolicy) and logs it.
    private func alertIfNeeded(_ update: RelayUpdate) {
        guard let target else { return }
        alerts.threshold = settings.alertThreshold
        alerts.sound = settings.alertSound
        let context = AlertContext(monitoring: monitoring, watchingWindow: !monitoring && target.isFrontmost)
        guard let decision = alerts.consider(update, context: context, now: Date()) else { return }
        if decision.style == .inView { flash = (update.id, Date()) }
        study.log("alert", String(format: "%@%@ %@: %@; latency=%.1fs; front=%@", decision.style.rawValue,
                                  decision.coalesced ? " (joined)" : "", update.importance.rawValue, update.title,
                                  Date().timeIntervalSince(update.at), WatchTarget.frontmostDescription()))
        onAlert?(update, decision)
    }

    /// The user looked at the changes: clears the badge and takes the alert down.
    func markAlertsSeen(_ how: String) {
        if alerts.unseen > 0 { study.log("alerts-seen", "\(how); unseen=\(alerts.unseen)") }
        alerts.markSeen()
        onAlertsSeen?()
    }

    // MARK: Switching

    /// Step away / I'm back, or Option+Shift+R.
    func toggleMonitoring() {
        guard isRecording else {
            problem = Problem(message: "Choose a window to watch first.", fix: .chooseWindow)
            return
        }
        var a = attention
        let change = a.toggle(now: Date())
        attention = a
        if a.override { study.log("override", a.monitoring ? "to monitoring" : "to detailed") }
        apply(change, cause: "manual")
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

    // MARK: Simulated camera (demo and test hook)

    /// When set, Camera mode is fed these readings instead of the webcam, so a demo or a
    /// scripted test can exercise the real switching logic (smoothing, debounce, recap).
    private var simulatedPresent: Bool?
    private var simulationTimer: Timer?

    /// Switches to Camera mode driven by simulated readings: present or away.
    func simulatePresence(_ present: Bool) {
        simulatedPresent = present
        Diagnostics.log("simulated camera: \(present ? "present" : "away")")
        if attention.mode != .camera { setMode(.camera) } else if isRecording { startCamera() }
    }

    private func startCamera() {
        if simulatedPresent != nil {
            guard simulationTimer == nil else { return }
            // About the rate of real camera readings.
            simulationTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let present = self.simulatedPresent else { return }
                    self.cameraReading(present)
                }
            }
            return
        }
        Task {
            guard await CameraPresence.requestAccess() else {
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
        if let change { apply(change, cause: "camera") }
    }

    private func apply(_ change: AttentionChange, cause: String) {
        let now = Date()
        let phase: String
        if case .leftScreen = change { phase = "here" } else { phase = "away" }
        Diagnostics.log(String(format: "%@ for %.0f s: %d changed frames%@", phase, now.timeIntervalSince(lastSwitchAt),
                               framesSinceSwitch, settings.keepWindowLive ? "" : " (window fully covered)"))
        framesSinceSwitch = 0
        lastSwitchAt = now
        switch change {
        case .leftScreen:
            setRecap(nil)
            onMonitoringChanged?(true)
            study.log("monitor-on", cause)
            markAlertsSeen("large view")
        case let .returned(awayAt, at):
            onMonitoringChanged?(false)
            let recap = Recap(updates: timeline.updates, awayAt: awayAt, returnedAt: at)
            study.log("monitor-off", "\(cause); away=\(Int(at.timeIntervalSince(awayAt)))s")
            study.log("recap-shown", "total=\(recap.total); shown=\(recap.during.count)")
            setRecap(recap)
            markAlertsSeen("recap")
        }
    }

    private func setRecap(_ recap: Recap?) {
        self.recap = recap
        recapShownAt = recap == nil ? nil : Date()
        onRecapChanged?(recap)
    }
}
