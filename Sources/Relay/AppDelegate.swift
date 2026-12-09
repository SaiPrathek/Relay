import AppKit
import Carbon
import RelayCore
import ScreenCaptureKit
import SwiftUI
import UserNotifications

/// A borderless panel that floats above other apps without taking focus from them.
final class FloatingPanel: NSPanel {
    init(level: NSWindow.Level) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        // Set after isFloatingPanel, which resets the level to .floating.
        self.level = level
        hidesOnDeactivate = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    }

    override var canBecomeKey: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var bar: FloatingPanel!
    private var monitorPanel: FloatingPanel?
    private var recapPanel: FloatingPanel?
    private var settingsWindow: NSWindow?
    private var studyWindow: NSWindow?
    private var historyWindow: NSWindow?
    private var summaryWindow: NSWindow?
    private var hotKeys: [HotKey] = []
    private var alertPanel: FloatingPanel?
    private let alertState = AlertState()
    private var alertHide: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        buildBar()
        hotKeys = [
            HotKey(key: kVK_ANSI_R, id: 1) { [weak self] in self?.model.toggleMonitoring() },
            // Study: the researcher marks "Noticed update" while the tester's app stays in front
            // (switching to the Study Console delayed the mark and put Chrome in front, which
            // suppresses alerts). The tick confirms the mark without looking.
            HotKey(key: kVK_ANSI_N, id: 2) { [weak self] in
                self?.model.study.log("noticed-update", "hotkey", source: "researcher")
                NSSound(named: "Tink")?.play()
            },
        ]
        // Developer hook for scripted tests: posting this distributed notification
        // presses Step away / I'm back.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("edu.cse518.relay.toggle"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.toggleMonitoring() }
        }
        // Demo hooks: "watch" starts recording the window whose title contains the text in
        // `object`; "presence" with "present" or "away" drives Camera mode without the webcam.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("edu.cse518.relay.watch"), object: nil, queue: .main) { [weak self] note in
            guard let text = note.object as? String else { return }
            MainActor.assumeIsolated { self?.watchWindow(matching: text) }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("edu.cse518.relay.presence"), object: nil, queue: .main) { [weak self] note in
            let present = (note.object as? String) != "away"
            MainActor.assumeIsolated { self?.model.simulatePresence(present) }
        }
        // Demo hook for recording the demo video: "history", "settings", "study", "stop",
        // "bookmark" (saves the newest change), "mode-manual", "close" (closes Relay's windows).
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("edu.cse518.relay.show"), object: nil, queue: .main) { [weak self] note in
            let what = note.object as? String ?? ""
            MainActor.assumeIsolated { self?.demoShow(what) }
        }
        // Study hook: "P03|manual" sets the Study Console's participant and condition and
        // logs a researcher session-start, so block scripts cannot leave the defaults in place.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("edu.cse518.relay.study"), object: nil, queue: .main) { [weak self] note in
            let parts = (note.object as? String ?? "").split(separator: "|").map(String.init)
            MainActor.assumeIsolated {
                guard let self, parts.count == 2, StudyLog.conditions.contains(parts[1]) else { return }
                self.model.study.participant = parts[0]
                self.model.study.condition = parts[1]
                self.model.study.log("session-start", "block script", source: "researcher")
            }
        }
        // Demo hook: sets Focus, e.g. "Bitcoin above $44,250".
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("edu.cse518.relay.focus"), object: nil, queue: .main) { [weak self] note in
            let text = note.object as? String ?? ""
            MainActor.assumeIsolated {
                self?.model.focus = text
                self?.model.study.log("focus", text)
            }
        }
        model.onMonitoringChanged = { [weak self] on in self?.setMonitorVisible(on) }
        model.onRecapChanged = { [weak self] recap in self?.showRecap(recap) }
        model.onTargetFrameChanged = { [weak self] in self?.positionOverlays() }
        model.onSessionEnded = { [weak self] summary in self?.showSummary(summary) }
        model.onAlert = { [weak self] update, decision in self?.alert(update, decision) }
        model.onAlertsSeen = { [weak self] in self?.hideAlert() }
        if Bundle.main.bundleIdentifier != nil { UNUserNotificationCenter.current().delegate = self }
        checkScreenPermission()
        watchFromLaunchArguments()
    }

    private func demoShow(_ what: String) {
        switch what {
        case "history": showHistory()
        case "settings": showSettings()
        case "study": showStudy()
        case "stop": model.stop()
        case "bookmark": if let last = model.timeline.updates.last { model.toggleBookmark(last) }
        case "mode-manual": model.setMode(.manual)
        case "close":
            for w in [settingsWindow, studyWindow, historyWindow, summaryWindow] { w?.close() }
        default: break
        }
    }

    /// `open -a Relay --args --watch "SkyPort"` starts recording the first window whose
    /// title or app name contains the text, e.g. to set up a study session.
    private func watchFromLaunchArguments() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--watch"), i + 1 < args.count else { return }
        watchWindow(matching: args[i + 1])
    }

    private func watchWindow(matching text: String) {
        let wanted = text.lowercased()
        Task {
            for _ in 0..<10 {
                if let window = try? await ScreenWatcher.availableWindows().first(where: {
                    ($0.title ?? "").lowercased().contains(wanted)
                        || ($0.owningApplication?.applicationName ?? "").lowercased().contains(wanted)
                }) {
                    model.watch(window)
                    return
                }
                try? await Task.sleep(for: .seconds(1))
            }
            Diagnostics.log("--watch: no window matching \(wanted)")
        }
    }

    /// Clicking the Dock icon brings the toolbar back if it was covered.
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
            setFocus: { [weak self] in self?.askForFocus() },
            openDashboards: { [weak self] in self?.openDashboards() },
            openStudy: { [weak self] in self?.showStudy() },
            openHistory: { [weak self] in self?.showHistory() },
            openSettings: { [weak self] in self?.showSettings() },
            fix: { [weak self] fix in self?.fix(fix) },
            quit: { NSApp.terminate(nil) }
        )
        let host = NSHostingController(rootView: ControlBarView(model: model, settings: model.settings, actions: actions))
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
        bar.orderFrontRegardless()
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
                if !window.isOnScreen { title += "  (full screen)" }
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
        guard let window = item.representedObject as? SCWindow else { return }
        model.watch(window)
    }

    private func askForFocus() {
        let alert = NSAlert()
        alert.messageText = "What should Relay pay attention to?"
        alert.informativeText = "Optional. For example “Flight RA 218”, “the Northside match” or “ACME crossing $185”. Leave empty to let Relay decide."
        let field = NSTextField(string: model.focus)
        field.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            model.focus = field.stringValue.trimmingCharacters(in: .whitespaces)
            model.study.log("focus", model.focus)
        }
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
        }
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
            return
        }
        if monitorPanel == nil {
            let panel = FloatingPanel(level: .floating)
            panel.hasShadow = false
            panel.contentView = NSHostingView(rootView: MonitorView(
                model: model, settings: model.settings, sessions: model.sessions) { [weak self] in
                self?.model.toggleMonitoring()
            })
            monitorPanel = panel
        }
        positionOverlays()
        monitorPanel?.orderFrontRegardless()
        bar.orderFrontRegardless()
    }

    private func showRecap(_ recap: Recap?) {
        guard let recap else {
            recapPanel?.orderOut(nil)
            recapPanel = nil
            return
        }
        let panel = recapPanel ?? FloatingPanel(level: .floating)
        let host = NSHostingController(rootView: RecapView(
            recap: recap, sessions: model.sessions,
            onBookmark: { [weak self] update in self?.model.toggleBookmark(update) },
            onDismiss: { [weak self] in self?.model.dismissRecap() }))
        host.sizingOptions = .preferredContentSize
        panel.contentViewController = host
        recapPanel = panel
        positionOverlays()
        panel.orderFrontRegardless()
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
            let visible = NSScreen.screens.first { $0.frame.intersects(area) }?.visibleFrame ?? area
            var origin = NSPoint(x: area.maxX - size.width - 20, y: area.maxY - size.height - 20)
            origin.x = min(max(origin.x, visible.minX + 10), visible.maxX - size.width - 10)
            origin.y = min(max(origin.y, visible.minY + 10), visible.maxY - size.height - 10)
            recapPanel.setFrame(NSRect(origin: origin, size: size), display: true)
        }
    }

    // MARK: Alerts

    /// Above full-screen apps and the toolbar; joins every Space without taking focus.
    private static let alertLevel = NSWindow.Level.popUpMenu
    private static let toastSeconds: Double = 6

    private func alert(_ update: RelayUpdate, _ decision: AlertDecision) {
        if decision.sound {
            NSSound(named: update.importance == .action ? "Glass" : "Tink")?.play()
        }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: "Relay: \(update.title)",
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
        if model.settings.alertNotifications, !decision.coalesced { postNotification(update) }
        // With the large view up the change flashes there (MonitorView); no panel.
        guard decision.style != .inView else { return }
        let showing = alertPanel?.isVisible == true
        alertState.appName = model.target?.appName ?? "window"
        alertState.bundleID = model.target?.bundleID
        alertState.add(update, style: decision.style, replacing: !showing)
        if alertPanel == nil {
            let panel = FloatingPanel(level: Self.alertLevel)
            let host = NSHostingController(rootView: AlertView(
                state: alertState, sessions: model.sessions,
                onOpen: { [weak self] in self?.openWatchedWindow() },
                onBookmark: { [weak self] update in self?.model.toggleBookmark(update) },
                onDismiss: { [weak self] in
                    self?.model.study.log("alert-dismissed")
                    self?.hideAlert()
                }))
            host.sizingOptions = .preferredContentSize
            panel.contentViewController = host
            alertPanel = panel
        }
        positionAlert()
        alertPanel?.orderFrontRegardless()
        // A toast hides itself; a banner waits for the user.
        alertHide?.cancel()
        if alertState.style == .toast {
            alertHide = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.toastSeconds))
                guard !Task.isCancelled else { return }
                self?.model.study.log("alert-expired")
                self?.hideAlert()
            }
        }
    }

    /// Top centre of the screen the pointer is on, where the user is working.
    private func positionAlert() {
        guard let panel = alertPanel, let view = panel.contentViewController?.view else { return }
        view.layoutSubtreeIfNeeded()
        let size = view.fittingSize
        let mouse = NSEvent.mouseLocation
        guard let visible = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame else { return }
        panel.setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 12,
                              width: size.width, height: size.height), display: true)
    }

    private func hideAlert() {
        alertHide?.cancel()
        alertHide = nil
        alertPanel?.orderOut(nil)
        alertState.items = []
    }

    /// Open on the alert: brings the watched app forward, where the change is.
    private func openWatchedWindow() {
        model.study.log("alert-opened")
        // By the owner of the watched window: two copies of an app (two Chrome
        // profiles) share a bundle identifier.
        if let pid = model.target.flatMap({ WatchTarget.ownerPID(of: $0.windowID) }),
           let app = NSRunningApplication(processIdentifier: pid) {
            app.activate()
        } else if let id = model.target?.bundleID,
                  let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
            app.activate()
        }
        model.markAlertsSeen("alert")
    }

    private func postNotification(_ update: RelayUpdate) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = (update.importance == .action ? "Needs action · " : "Important · ") + (model.target?.appName ?? "Relay")
        content.body = update.detail.isEmpty ? update.title : "\(update.title)\n\(update.detail)"
        // Relay plays its own sound.
        content.sound = nil
        content.interruptionLevel = update.importance == .action ? .timeSensitive : .active
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: update.id.uuidString,
                                                                    content: content, trigger: nil))
    }

    // MARK: Windows

    private func showSettings() {
        settingsWindow = settingsWindow ?? makeWindow(
            title: "Relay Settings",
            view: SettingsView(settings: model.settings) { [weak self] pane in self?.openPrivacy(pane) })
        present(settingsWindow!)
    }

    private func showStudy() {
        studyWindow = studyWindow ?? makeWindow(title: "Relay Study Console", view: StudyView(study: model.study))
        present(studyWindow!)
    }

    private func showHistory() {
        if historyWindow == nil {
            let window = makeWindow(title: "Relay History", view: HistoryView(sessions: model.sessions) { [weak self] info, format in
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
        let window = makeWindow(title: "Recording Stopped", view: SessionSummaryView(
            summary: summary, sessions: model.sessions,
            export: { [weak self] info, format in self?.export(info, as: format) },
            openHistory: { [weak self] in
                self?.summaryWindow?.close()
                self?.showHistory()
            },
            done: { [weak self] in self?.summaryWindow?.close() }))
        summaryWindow = window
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
        // macOS may refuse to activate Relay when another app is in front (for example
        // when History opens from a shortcut or the session ends on its own), which
        // would leave the window behind that app.
        window.orderFrontRegardless()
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

extension AppDelegate: UNUserNotificationCenterDelegate {
    /// Relay is often the active app while it records, so show notifications anyway.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    /// Clicking a notification opens the watched app, like Open on the banner.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in
            self.openWatchedWindow()
            completionHandler()
        }
    }
}
