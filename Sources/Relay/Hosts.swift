import AppKit
import RelayCore
import RelayUI
import SwiftUI

/// Connects the away view to the live model, refreshing every second.
struct MonitorHost: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: Settings
    @ObservedObject var sessions: SessionStore
    let onReturn: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            MonitorScreen(state: state(now: context.date), onReturn: onReturn,
                          onBookmark: { model.toggleBookmark(id: $0) }, onStillHere: { model.stillHere() })
                .environment(\.textScale, settings.textScale)
        }
    }

    private func state(now: Date) -> MonitorState {
        MonitorState.build(
            appName: model.target?.appName ?? "", timeline: model.timeline, store: model.store,
            awayAt: model.attention.awayAt, lookback: settings.lookback, minImportance: settings.minImportance,
            bookmarked: Set(sessions.current?.bookmarks ?? []),
            live: .init(lastScreenChangeAt: model.lastScreenChangeAt, reading: model.reading, lastReadAt: model.lastReadAt,
                        lastReadFromText: model.lastReadSource == .text, hasProblem: model.problem != nil,
                        local: settings.backend == .local,
                        problem: model.problem.map { $0.fix == .cameraPermission ? nil : $0.message } ?? nil,
                        fullCheck: settings.heartbeat),
            glance: GlanceSizing(distance: settings.viewingDistance.metres, millimetresPerPoint: Display.millimetresPerPoint()),
            now: now, cause: model.switchCause)
    }
}

/// The recap card on a popover material. Built live from the timeline, so a change the
/// model finishes reading after the user returned still appears.
struct RecapHost: View {
    @ObservedObject var model: AppModel
    @ObservedObject var sessions: SessionStore
    let maxListHeight: CGFloat
    let onResize: () -> Void
    let onDismiss: () -> Void
    @StateObject private var form = RecapForm()

    var body: some View {
        let state = recapState
        RecapCard(state: state, showEarlier: $form.showEarlier, onBookmark: { model.toggleBookmark(id: $0) },
                  onDismiss: onDismiss, maxListHeight: maxListHeight)
            .environment(\.textScale, model.settings.textScale)
            .onChange(of: state.during.count) { onResize() }
            .onChange(of: form.showEarlier) { onResize() }
            .background(VisualEffectBackground(material: .popover))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

extension RecapHost {
    var recapState: RecapState {
        guard let recap = model.recap else {
            return .empty
        }
        let live = Recap(updates: model.timeline.updates, awayAt: recap.awayAt, returnedAt: recap.returnedAt)
        var state = RecapState.build(live, bookmarked: Set(sessions.current?.bookmarks ?? []), cause: model.switchCause)
        state.stillReading = model.reading
        return state
    }
}

final class RecapForm: ObservableObject {
    @Published var showEarlier = false
}

/// A behind-window material. Kept in the app because offscreen renders cannot draw it.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) { view.material = material }
}

enum Display {
    /// Physical size of one point on the main display, for glance sizing.
    static func millimetresPerPoint() -> Double {
        guard let screen = NSScreen.main,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        else { return 0.2 }
        let mm = CGDisplayScreenSize(number)
        return mm.width > 0 ? mm.width / screen.frame.width : 0.2
    }
}

final class OnboardingForm: ObservableObject {
    /// nil while checking; then nil (ready) or a problem message.
    @Published var problem: String??
}

/// The first-run guide with the live reading check.
struct OnboardingHost: View {
    @ObservedObject var form: OnboardingForm
    let openSettings: () -> Void
    let done: () -> Void

    var body: some View {
        OnboardingCard(readingProblem: form.problem, onOpenSettings: openSettings, onDone: done)
            .background(VisualEffectBackground(material: .popover))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
