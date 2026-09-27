import AVFoundation
import CoreGraphics
import RelayCore
import RelayUI
import SwiftUI

/// Form state kept in an object: the Command Line Tools lack SwiftUI's @State macro plugin.
final class SettingsForm: ObservableObject {
    @Published var key = ""
    @Published var saved = false
    @Published var localStatus: String?
    @Published var checking = false
}

/// Connects the Settings screen to the stored settings, the Keychain and the model check.
struct SettingsView: View {
    @ObservedObject var settings: Settings
    let openPrivacy: (String) -> Void
    @StateObject private var form = SettingsForm()

    var body: some View {
        SettingsScreen(
            values: Binding(get: { settings.values }, set: { settings.values = $0 }),
            key: $form.key,
            status: SettingsStatus(hasAPIKey: settings.hasAPIKey, keySaved: form.saved, checking: form.checking,
                                   localStatus: form.localStatus, screenAllowed: CGPreflightScreenCaptureAccess(),
                                   cameraAllowed: AVCaptureDevice.authorizationStatus(for: .video) == .authorized),
            actions: SettingsActions(
                check: check,
                saveKey: {
                    form.saved = settings.setAPIKey(form.key)
                    form.key = ""
                },
                removeKey: {
                    settings.setAPIKey("")
                    form.saved = false
                },
                openPrivacy: openPrivacy))
            .environment(\.textScale, settings.textScale)
            .onAppear { if settings.backend == .local { check() } }
    }

    static func rateLabel(_ fps: Double) -> String { SettingsValues.rateLabel(fps) }

    private func check() {
        form.checking = true
        Task { @MainActor in
            form.localStatus = await ScreenReader.checkLocal(model: settings.localModel) ?? "Ready"
            form.checking = false
        }
    }
}
