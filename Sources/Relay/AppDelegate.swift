import AppKit
import Carbon
import Combine
import RelayCore
import ScreenCaptureKit
import SwiftUI

/// A borderless panel that floats above other apps without taking focus from them.
final class FloatingPanel: NSPanel {
    /// `allSpaces`: the control bar follows the user to every Space; the away view and
    /// recap belong to the watched window and stay on its Space.
    init(level: NSWindow.Level, allSpaces: Bool = true) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        // Set after isFloatingPanel, which resets the level to .floating.
        self.level = level
        hidesOnDeactivate = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        collectionBehavior = allSpaces ? [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
                                       : [.fullScreenAuxiliary, .moveToActiveSpace]
    }

    override var canBecomeKey: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var bar: FloatingPanel!
    private let focusForm = FocusForm()
    private var monitorPanel: FloatingPanel?
    private var recapPanel: FloatingPanel?
    private var onboardingPanel: FloatingPanel?
    private var settingsWindow: NSWindow?
    private var studyWindow: NSWindow?
    private var historyWindow: NSWindow?
    private var summaryWindow: NSWindow?
    private var hotKey: HotKey?
    private var watching: AnyCancellable?
    private var conditionWatch: AnyCancellable?
    /// ⌃⌥1…8: the study console's marks, from any app.
    private var studyKeys: [HotKey] = []
    /// Scenario events from the demo dashboards, logged as ground truth for the study.
    private let bridge = StudyBridge()

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        buildBar()
        hotKey = HotKey { [weak self] in self?.model.toggleMonitoring(cause: .hotkey) }
        // The shortcut is held only while a window is watched, and not in the study's
        // baseline condition, where the participant has no Relay views. In the baseline
        // the bar is hidden while tracking too; Window › Show Toolbar brings it back.
        watching = Publishers.CombineLatest3(model.$target.map { $0 != nil }, model.study.$condition,
                                             model.$timeline.map(\.isTracking))
            .map { (recording: $0, baseline: $1 == "baseline", tracking: $2) }
            .removeDuplicates { $0 == $1 }
            .sink { [weak self] state in
                guard let self, let hotKey = self.hotKey else { return }
                if state.baseline, state.tracking { self.bar.orderOut(nil) } else { self.bar.orderFrontRegardless() }
                guard state.recording, !state.baseline else { return hotKey.unregister() }
                if !hotKey.register() {
                    self.model.problem = Problem(message: "Another app is using \(Shortcut.label), so the shortcut will not work. Use the Step away button.")
                }
            }
        // The console's condition sets how Relay switches.
        conditionWatch = model.study.$condition.removeDuplicates().sink { [weak self] condition in
            self?.model.setMode(condition == "camera" ? .camera : .manual)
        }
        // Developer hook for scripted tests: posting this distributed notification
        // presses Step away / I'm back.
        // Only when launched with --dev, so no other process can switch the view.
        if CommandLine.arguments.contains("--dev") { DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("edu.cse518.relay.toggle"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.toggleMonitoring() }
        } }
        model.onMonitoringChanged = { [weak self] on in self?.setMonitorVisible(on) }
        model.onRecapChanged = { [weak self] recap in self?.showRecap(recap) }
        model.onTargetFrameChanged = { [weak self] in self?.positionOverlays() }
        // The overlays belong to the watched window: hide them when it is on another Space.
        model.onTargetVisibilityChanged = { [weak self] visible in
            guard let self else { return }
            for panel in [self.monitorPanel, self.recapPanel].compactMap({ $0 }) where panel.contentView != nil {
                if visible { self.showAboveTarget(panel) } else { panel.orderOut(nil) }
            }
        }
        model.onSessionEnded = { [weak self] summary in self?.showSummary(summary) }
        bridge.onEvent = { [weak self] kind, detail in self?.model.study.log(kind, detail, source: "scenario") }
        bridge.start()
        checkScreenPermission()
        if !model.settings.onboarded { showOnboarding() }
        watchFromLaunchArguments()
    }

    /// `open -a Relay --args --watch "SkyPort"` starts recording the first window whose
    /// title or app name contains the text, e.g. to set up a study session.
    private func watchFromLaunchArguments() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--watch"), i + 1 < args.count else { return }
        let wanted = args[i + 1].lowercased()
        Task {
            for _ in 0..<10 {
                if let window = try? await ScreenWatcher.availableWindows().first(where: {
                    ($0.title ?? "").lowercased().contains(wanted)
                        || ($0.owningApplication?.applicationName ?? "").lowercased().contains(wanted)
                }) {
                    model.watch(window)
                    // `--start` tracks at once, so the whole run is saved (scripted checks).
                    if args.contains("--start") { model.startTracking() }
                    return
                }
                try? await Task.sleep(for: .seconds(1))
            }
            Diagnostics.log("--watch: no window matching \(wanted)")
        }
    }

    /// Clicking the Dock icon brings the toolbar back if it was covered or hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        bar.orderFrontRegardless()
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if model.problem?.fix == .screenPermission { checkScreenPermission() }
    }

    /// Tests permission by listing windows, which is what Relay actually needs, and
    /// clears a stale warning once access works.
    private func checkScreenPermission() {
        Task {
            let preflight = CGPreflightScreenCaptureAccess()
            var listed = false
            do {
                _ = try await ScreenWatcher.availableWindows()
                listed = true
            } catch {}
            Diagnostics.log("screen permission: preflight=\(preflight) listWindows=\(listed)")
            if listed {
                if model.problem?.fix == .screenPermission { model.problem = nil }
            } else {
                model.problem = Problem(message: "Relay needs Screen Recording permission. After allowing it, quit and reopen Relay.",
                                        fix: .screenPermission)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Quitting while tracking first saves the session and shows its summary, so the
    /// user sees what was recorded; closing the summary then quits.
    private var quitAfterSummary = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.isTracking, !quitAfterSummary else { return .terminateNow }
        quitAfterSummary = true
        model.stopNow()
        return summaryWindow?.isVisible == true ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stopWatching()
    }

    @objc private func menuSettings() { showSettings() }
    @objc private func menuStudy() { showStudy() }
    @objc private func menuHistory() { showHistory() }
    @objc private func menuDashboards() { openDashboards() }
    @objc private func menuShowBar() { bar.orderFrontRegardless() }

    // MARK: Control bar

    private func buildBar() {
        bar = FloatingPanel(level: .statusBar)
        bar.isMovableByWindowBackground = true
        let actions = BarActions(
            chooseWindow: { [weak self] in self?.chooseWindow() },
            explainCamera: { [weak self] agreed in self?.explainCamera(then: agreed) },
            // The bar is a non-activating panel: make it key so the Focus field gets typing,
            // then put the cursor in the field once SwiftUI has drawn it.
            focusStarted: { [weak self] in
                guard let bar = self?.bar else { return }
                bar.makeKey()
                DispatchQueue.main.async {
                    if let field = bar.contentView.flatMap(Self.firstTextField) { bar.makeFirstResponder(field) }
                }
            },
            focusEnded: { [weak self] in
                // Ordering the panel out and back in hands key status back to the other app.
                guard let bar = self?.bar else { return }
                bar.makeFirstResponder(nil)
                bar.orderOut(nil)
                bar.orderFrontRegardless()
            },
            openDashboards: { [weak self] in self?.openDashboards() },
            openStudy: { [weak self] in self?.showStudy() },
            openHistory: { [weak self] in self?.showHistory() },
            openSettings: { [weak self] in self?.showSettings() },
            fix: { [weak self] fix in self?.fix(fix) },
            // Recording and the hotkey carry on; the Dock icon or ⌘B brings the bar back.
            hideBar: { [weak self] in
                self?.bar.orderOut(nil)
                self?.model.study.log("bar-hidden")
            },
            quit: { NSApp.terminate(nil) }
        )
        let host = NSHostingController(rootView: BarHost(model: model, settings: model.settings, focus: focusForm, actions: actions))
        host.sizingOptions = .preferredContentSize
        bar.contentViewController = host
        let size = host.view.fittingSize
        bar.setContentSize(size)
        // Reopen where the user last left the bar, if that spot is still on a screen.
        let restored = bar.setFrameUsingName("RelayBar")
            && NSScreen.screens.contains { $0.visibleFrame.intersects(bar.frame) }
        if !restored {
            // Bottom centre of the screen the pointer is on, clear of the Dock.
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
            if let visible = screen?.visibleFrame {
                bar.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 24))
            }
        }
        bar.setFrameAutosaveName("RelayBar")
        // The bar grows when the Focus field or a problem appears: keep it on screen.
        NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: bar, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepBarOnScreen() }
        }
        bar.orderFrontRegardless()
    }

    /// The first-run guide, above the bar, with a live check that reading works.
    private func showOnboarding() {
        let form = OnboardingForm()
        let panel = FloatingPanel(level: .statusBar)
        let host = NSHostingController(rootView: OnboardingHost(form: form, openSettings: { [weak self] in self?.showSettings() },
                                                                 done: { [weak self] in
            self?.model.settings.onboarded = true
            self?.onboardingPanel?.orderOut(nil)
            self?.onboardingPanel = nil
        }))
        host.sizingOptions = .preferredContentSize
        panel.contentViewController = host
        let size = host.view.fittingSize
        panel.setContentSize(size)
        panel.setFrameOrigin(NSPoint(x: bar.frame.midX - size.width / 2, y: bar.frame.maxY + 12))
        onboardingPanel = panel
        panel.orderFrontRegardless()
        let settings = model.settings
        Task { @MainActor in
            form.problem = .some(settings.backend == .local ? await ScreenReader.checkLocal(model: settings.localModel)
                                     : (settings.hasAPIKey ? nil : "Add an Anthropic API key in Settings."))
            self.keepPanelOnScreen(panel)
        }
        keepPanelOnScreen(panel)
    }

    private func keepPanelOnScreen(_ panel: NSPanel) {
        guard let visible = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        var f = panel.frame
        f.origin.x = min(max(f.origin.x, visible.minX), visible.maxX - f.width)
        f.origin.y = min(max(f.origin.y, visible.minY), visible.maxY - f.height)
        panel.setFrame(f, display: true)
    }

    private func keepBarOnScreen() {
        guard let visible = (bar.screen ?? NSScreen.main)?.visibleFrame else { return }
        var frame = bar.frame
        frame.origin.x = min(max(frame.origin.x, visible.minX), visible.maxX - frame.width)
        frame.origin.y = min(max(frame.origin.y, visible.minY), visible.maxY - frame.height)
        if frame != bar.frame { bar.setFrame(frame, display: true) }
    }

    static func firstTextField(_ view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        for sub in view.subviews { if let found = firstTextField(sub) { return found } }
        return nil
    }

    /// Lists windows the way the screenshot toolbar does, grouped by app.
    private func chooseWindow() {
        Task {
            let windows: [SCWindow]
            do {
                windows = try await ScreenWatcher.availableWindows()
            } catch {
                CGRequestScreenCaptureAccess()
                model.problem = Problem(message: "Relay needs Screen Recording permission to list windows. Allow it, then reopen Relay.",
                                        fix: .screenPermission)
                return
            }
            let menu = NSMenu()
            if windows.isEmpty {
                menu.addItem(withTitle: "No windows available", action: nil, keyEquivalent: "")
            }
            var lastApp: String?
            for window in windows {
                let app = window.owningApplication?.applicationName ?? "Window"
                if app != lastApp {
                    if lastApp != nil { menu.addItem(.separator()) }
                    let header = NSMenuItem(title: app, action: nil, keyEquivalent: "")
                    if let id = window.owningApplication?.bundleIdentifier,
                       let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                        let icon = NSWorkspace.shared.icon(forFile: url.path)
                        icon.size = NSSize(width: 16, height: 16)
                        header.image = icon
                    }
                    header.isEnabled = false
                    menu.addItem(header)
                    lastApp = app
                }
                var title = (window.title?.isEmpty == false ? window.title! : "Untitled window")
                if !window.isOnScreen || !WatchTarget.onDisplay(window.frame) { title += "  (hidden)" }
                let item = NSMenuItem(title: "    " + title, action: #selector(windowPicked(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = window
                if window.windowID == model.target?.windowID { item.state = .on }
                menu.addItem(item)
            }
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
    }

    @objc private func windowPicked(_ item: NSMenuItem) {
        guard let window = item.representedObject as? SCWindow, window.windowID != model.target?.windowID else { return }
        // Switching windows ends the current session: ask first.
        if model.isTracking, let current = model.target {
            let alert = NSAlert()
            alert.messageText = "Stop tracking “\(current.displayName)”?"
            alert.informativeText = "Its session is saved, and Relay starts watching “\(window.title ?? "the new window")” in standby."
            alert.addButton(withTitle: "Switch Window")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        model.watch(window)
    }

    private func openDashboards() {
        guard let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Dashboards") else {
            model.problem = Problem(message: "The demo dashboards are missing from this build. Rebuild with scripts/build-app.sh.")
            return
        }
        NSWorkspace.shared.open(url)
    }

    private func fix(_ fix: Problem.Fix) {
        switch fix {
        case .screenPermission:
            CGRequestScreenCaptureAccess()
            openPrivacy("Privacy_ScreenCapture")
        case .cameraPermission: openPrivacy("Privacy_Camera")
        case .settings: showSettings()
        case .chooseWindow: chooseWindow()
        case .showWindow: model.showTargetWindow()
        }
    }

    /// Informed consent before the camera is first used: what is checked, where, and
    /// what is kept. macOS asks for the permission itself afterwards.
    private func explainCamera(then agreed: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = "Switch automatically with the camera?"
        alert.informativeText = """
        Relay checks the camera about four times a second to see whether you are at the screen \
        and facing it. Frames are analysed on this Mac and never saved or sent anywhere.

        When you step away, the large view appears after about 3 seconds; when you return, the \
        window comes back with a recap. A green camera icon on the bar shows when the camera is on. \
        In a study session, only “present” and “away” are recorded.

        You can pause it with I'm back or switch to Manual at any time.
        """
        alert.addButton(withTitle: "Use Camera")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { agreed() }
    }

    private func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Monitoring view and recap

    private func setMonitorVisible(_ visible: Bool) {
        guard visible else {
            monitorPanel?.orderOut(nil)
            // Released while hidden, so it stops refreshing in the background.
            monitorPanel?.contentView = nil
            return
        }
        let panel = monitorPanel ?? FloatingPanel(level: .floating, allSpaces: false)
        panel.hasShadow = false
        if panel.contentView == nil {
            panel.contentView = NSHostingView(rootView: MonitorHost(
                model: model, settings: model.settings, sessions: model.sessions) { [weak self] in
                self?.model.toggleMonitoring()
            })
        }
        monitorPanel = panel
        positionOverlays()
        showAboveTarget(panel)
        bar.orderFrontRegardless()
    }

    /// Orders an overlay just above the watched window rather than above every window,
    /// so it never hides what the user is doing in another app.
    private func showAboveTarget(_ panel: NSPanel) {
        if let id = model.target?.windowID {
            panel.level = .normal
            panel.order(.above, relativeTo: Int(id))
        } else {
            panel.orderFrontRegardless()
        }
    }

    private func showRecap(_ recap: Recap?) {
        guard recap != nil else {
            recapPanel?.orderOut(nil)
            recapPanel = nil
            return
        }
        let panel = recapPanel ?? FloatingPanel(level: .floating, allSpaces: false)
        let screen = screenOfTarget()
        let host = NSHostingController(rootView: RecapHost(
            model: model, sessions: model.sessions, maxListHeight: (screen?.visibleFrame.height ?? 800) * 0.5,
            onResize: { [weak self] in self?.positionOverlays() },
            onDismiss: { [weak self] in self?.model.dismissRecap() }))
        host.sizingOptions = .preferredContentSize
        panel.contentViewController = host
        recapPanel = panel
        positionOverlays()
        showAboveTarget(panel)
    }

    /// The screen showing most of the watched window.
    private func screenOfTarget() -> NSScreen? {
        guard let area = model.target?.appKitFrame else { return NSScreen.main }
        return NSScreen.screens.max { a, b in
            let x = a.frame.intersection(area), y = b.frame.intersection(area)
            return (x.isNull ? 0 : x.width * x.height) < (y.isNull ? 0 : y.width * y.height)
        }
    }

    /// The monitoring view covers the watched window; the recap sits at its top-right.
    private func positionOverlays() {
        let area = model.target?.appKitFrame ?? NSScreen.main?.visibleFrame ?? .zero
        // Browsers and Electron apps stop drawing a window that is completely covered,
        // which would freeze what Relay sees. Leaving a thin strip of it uncovered
        // keeps it drawing.
        let cover = model.settings.keepWindowLive
            ? NSRect(x: area.minX, y: area.minY + 3, width: area.width, height: area.height - 3) : area
        monitorPanel?.setFrame(cover, display: true)
        if let recapPanel, let size = recapPanel.contentViewController?.view.fittingSize {
            let visible = screenOfTarget()?.visibleFrame ?? area
            let height = min(size.height, visible.height - 20)
            var origin = NSPoint(x: area.maxX - size.width - 20, y: area.maxY - height - 20)
            origin.x = min(max(origin.x, visible.minX + 10), visible.maxX - size.width - 10)
            origin.y = min(max(origin.y, visible.minY + 10), visible.maxY - height - 10)
            recapPanel.setFrame(NSRect(origin: origin, size: NSSize(width: size.width, height: height)), display: true)
        }
    }

    // MARK: Windows

    private func showSettings() {
        settingsWindow = settingsWindow ?? makeWindow(
            title: "Relay Settings",
            view: SettingsView(settings: model.settings) { [weak self] pane in self?.openPrivacy(pane) })
        present(settingsWindow!)
    }

    /// Registers the researcher's marks as global shortcuts the first time the console opens.
    private func registerStudyKeys() {
        guard studyKeys.isEmpty else { return }
        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8]
        for (mark, key) in zip(StudyState.marks, digits) {
            let hotKey = HotKey(keyCode: key, modifiers: controlKey | optionKey) { [weak self] in
                // Silent: a sound would tell the participant they were observed.
                self?.model.study.log(mark.kind, source: "researcher")
            }
            hotKey.register()
            studyKeys.append(hotKey)
        }
    }

    private func showStudy() {
        registerStudyKeys()
        studyWindow = studyWindow ?? makeWindow(title: "Relay Study Console", view: StudyHost(study: model.study))
        present(studyWindow!)
    }

    private func showHistory() {
        if historyWindow == nil {
            let window = makeWindow(title: "Relay History", view: HistoryView(sessions: model.sessions, settings: model.settings) { [weak self] info, format in
                self?.export(info, as: format)
            })
            window.styleMask.insert(.resizable)
            window.setContentSize(NSSize(width: 960, height: 620))
            window.center()
            window.setFrameAutosaveName("RelayHistory")
            historyWindow = window
        }
        model.sessions.reload()
        present(historyWindow!)
    }

    private func showSummary(_ summary: SessionSummary) {
        summaryWindow?.close()
        let window = makeWindow(title: "Recording Stopped", view: SummaryHost(
            summary: summary, sessions: model.sessions,
            export: { [weak self] info, format in self?.export(info, as: format) },
            openHistory: { [weak self] in
                self?.summaryWindow?.close()
                self?.showHistory()
            },
            done: { [weak self] in
                self?.summaryWindow?.close()
                if self?.quitAfterSummary == true { NSApp.terminate(nil) }
            },
            doneLabel: quitAfterSummary ? "Quit" : "Done"))
        summaryWindow = window
        if quitAfterSummary {
            window.title = "Session Saved"
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated { NSApp.terminate(nil) }
            }
        }
        present(window)
    }

    private func export(_ info: SessionInfo, as format: ExportFormat) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Relay \(info.id).\(format.fileExtension)"
        panel.canCreateDirectories = true
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try model.sessions.export(info, as: format, to: url)
            model.study.log("export", "\(info.id) \(format.rawValue)")
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    private func makeWindow(title: String, view: some View) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    private func present(_ window: NSWindow) {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Relay", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: "History and Saved Changes…", action: #selector(menuHistory), keyEquivalent: "y").target = self
        appMenu.addItem(withTitle: "Study Console…", action: #selector(menuStudy), keyEquivalent: "").target = self
        appMenu.addItem(withTitle: "Open Demo Dashboards", action: #selector(menuDashboards), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Relay", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Relay", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Show Toolbar", action: #selector(menuShowBar), keyEquivalent: "b").target = self
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.mainMenu = main
    }
}
