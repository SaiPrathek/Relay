import AVFoundation
import CoreGraphics
import RelayCore
import SwiftUI

/// Form state kept in an object: the Command Line Tools lack SwiftUI's @State macro plugin.
final class SettingsForm: ObservableObject {
    @Published var key = ""
    @Published var saved = false
    @Published var localStatus: String?
    @Published var checking = false
}

struct SettingsView: View {
    @ObservedObject var settings: Settings
    let openPrivacy: (String) -> Void
    @StateObject private var form = SettingsForm()

    var body: some View {
        Form {
            Section {
                Picker("Read screens", selection: $settings.backend) {
                    ForEach(ReadingBackend.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.radioGroup)
                if settings.backend == .local {
                    TextField("Ollama model", text: $settings.localModel, prompt: Text(LocalReading.defaultModel))
                    HStack {
                        Button("Check") { check() }.disabled(form.checking)
                        if form.checking {
                            ProgressView().controlSize(.small)
                        } else if let status = form.localStatus {
                            Label(status, systemImage: status == "Ready" ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(status == "Ready" ? .green : .orange).font(.callout)
                        }
                    }
                } else {
                    SecureField("Anthropic API key", text: $form.key,
                                prompt: Text(settings.hasAPIKey ? "Saved in Keychain" : "sk-ant-…"))
                    HStack {
                        Button("Save Key") {
                            form.saved = settings.setAPIKey(form.key)
                            form.key = ""
                        }
                        .disabled(form.key.trimmingCharacters(in: .whitespaces).isEmpty)
                        if settings.hasAPIKey {
                            Label(form.saved ? "Saved" : "Key stored", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green).font(.callout)
                            Spacer()
                            Button("Remove") { settings.setAPIKey(""); form.saved = false }
                        }
                    }
                    TextField("Claude model", text: $settings.model, prompt: Text(ScreenReading.defaultModel))
                }
            } header: {
                Text("Reading")
            } footer: {
                Text(settings.backend == .local
                     ? "Screenshots of the chosen window are read by a model running in Ollama on this Mac. Nothing leaves your computer."
                     : "Screenshots of the chosen window are sent to Anthropic to be read. The key is stored in your macOS Keychain.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Picker("Look at the window", selection: $settings.sampleRate) {
                    ForEach(Settings.sampleRates, id: \.self) { Text(Self.rateLabel($0)).tag($0) }
                }
                LabeledContent("Wait for the page to settle") {
                    Stepper(value: $settings.settle, in: 0.2...1.5, step: 0.1) {
                        Text(String(format: "%.1f s", settings.settle))
                    }
                }
                Picker("Count a change after", selection: $settings.requiredReads) {
                    Text("1 read (fastest)").tag(1)
                    Text("2 agreeing reads").tag(2)
                    Text("3 agreeing reads (safest)").tag(3)
                }
                LabeledContent("Model reading for other changes") {
                    Stepper(value: $settings.modelInterval, in: 10...300, step: 10) {
                        Text("at most every \(Int(settings.modelInterval)) s")
                    }
                }
                LabeledContent("Full check") {
                    Stepper(value: $settings.heartbeat, in: 30...600, step: 30) {
                        Text("every \(Int(settings.heartbeat)) s")
                    }
                }
            } header: {
                Text("Noticing changes")
            } footer: {
                Text("Relay only works when the window's pixels change. The model reads the whole window once and learns where the key facts are; after that, changes to them are read from the screen's text in about a tenth of a second. The model reads again when the page changes a lot, after a text change (to confirm it), and at the full check.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Picker("You usually watch from", selection: $settings.viewingDistance) {
                    ForEach(GlanceSizing.Distance.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                LabeledContent("Text size") {
                    Stepper(value: $settings.textScale, in: 0.8...1.6, step: 0.1) {
                        Text(String(format: "%.0f%%", settings.textScale * 100))
                    }
                }
            } header: {
                Text("Display")
            } footer: {
                Text("The large view sizes its text so it can be read at a glance from this distance (capital letters about 20 minutes of arc tall; the main change twice that). Text size scales every Relay screen.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Picker("Show changes from", selection: $settings.lookback) {
                    ForEach(Lookback.presets, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Show", selection: $settings.minImportance) {
                    Text("All changes").tag(Importance.normal)
                    Text("Important and action only").tag(Importance.important)
                    Text("Action needed only").tag(Importance.action)
                }
                Toggle("Keep the window updating while away", isOn: $settings.keepWindowLive)
                Picker("Notify me while away", selection: $settings.notifyLevel) {
                    Text("Needs action").tag(Importance?.some(.action))
                    Text("Important and needs action").tag(Importance?.some(.important))
                    Text("Never").tag(Importance?.none)
                }
            } header: {
                Text("Large view")
            } footer: {
                Text("Every change is still saved in the session; these settings only filter the large view. Fields that changed within the window show what they were before. Browsers and apps like Claude stop drawing a window that is completely covered, so the large view leaves a thin strip of it uncovered; turn this off only if the window keeps updating anyway.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Permissions") {
                HStack {
                    permission(CGPreflightScreenCaptureAccess())
                    Text("Screen Recording lets Relay capture the chosen window.")
                    Spacer()
                    Button("Open") { openPrivacy("Privacy_ScreenCapture") }
                }
                HStack {
                    permission(AVCaptureDevice.authorizationStatus(for: .video) == .authorized)
                    Text("Camera is used on this Mac only, for automatic switching. Frames are never saved.")
                    Spacer()
                    Button("Open") { openPrivacy("Privacy_Camera") }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { if settings.backend == .local { check() } }
    }

    private func permission(_ granted: Bool) -> some View {
        Image(systemName: granted ? "checkmark.circle.fill" : "circle.dashed")
            .foregroundStyle(granted ? Color.green : Color.secondary)
            .accessibilityLabel(granted ? "Allowed" : "Not allowed")
    }

    static func rateLabel(_ fps: Double) -> String {
        fps >= 1 ? "\(Int(fps)) time\(fps == 1 ? "" : "s") a second" : "every \(Int(1 / fps)) seconds"
    }

    private func check() {
        form.checking = true
        Task { @MainActor in
            form.localStatus = await ScreenReader.checkLocal(model: settings.localModel) ?? "Ready"
            form.checking = false
        }
    }
}
