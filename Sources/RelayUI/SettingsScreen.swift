import RelayCore
import SwiftUI

/// What the Settings screen asks its host to do.
public struct SettingsActions {
    public var check: () -> Void
    public var saveKey: () -> Void
    public var removeKey: () -> Void
    public var openPrivacy: (String) -> Void

    public init(check: @escaping () -> Void = {}, saveKey: @escaping () -> Void = {}, removeKey: @escaping () -> Void = {},
                openPrivacy: @escaping (String) -> Void = { _ in }) {
        self.check = check
        self.saveKey = saveKey
        self.removeKey = removeKey
        self.openPrivacy = openPrivacy
    }
}

/// Relay's settings, grouped the way the pipeline works: reading, noticing, display,
/// the large view and permissions.
public struct SettingsScreen: View {
    @Binding var values: SettingsValues
    @Binding var key: String
    let status: SettingsStatus
    let actions: SettingsActions

    public init(values: Binding<SettingsValues>, key: Binding<String>, status: SettingsStatus, actions: SettingsActions) {
        _values = values
        _key = key
        self.status = status
        self.actions = actions
    }

    public var body: some View {
        Form {
            Section {
                Picker("Read screens", selection: $values.backend) {
                    ForEach(ReadingBackend.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.radioGroup)
                if values.backend == .local {
                    TextField("Ollama model", text: $values.localModel, prompt: Text(LocalReading.defaultModel))
                    HStack {
                        Button("Check", action: actions.check).disabled(status.checking)
                        if status.checking {
                            ProgressView().controlSize(.small)
                        } else if let s = status.localStatus {
                            Label(s, systemImage: s == "Ready" ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(s == "Ready" ? .green : .orange).font(.callout)
                        }
                    }
                } else {
                    SecureField("Anthropic API key", text: $key,
                                prompt: Text(status.hasAPIKey ? "Saved in Keychain" : "sk-ant-…"))
                    HStack {
                        Button("Save Key", action: actions.saveKey)
                            .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                        if status.hasAPIKey {
                            Label(status.keySaved ? "Saved" : "Key stored", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green).font(.callout)
                            Spacer()
                            Button("Remove", action: actions.removeKey)
                        }
                    }
                    TextField("Claude model", text: $values.model, prompt: Text(ScreenReading.defaultModel))
                }
            } header: {
                Text("Reading")
            } footer: {
                footer(values.backend == .local
                       ? "Screenshots of the chosen window are read by a model running in Ollama on this Mac. Nothing leaves your computer."
                       : "Screenshots of the chosen window are sent to Anthropic to be read. The key is stored in your macOS Keychain.")
            }

            Section {
                Picker("Look at the window", selection: $values.sampleRate) {
                    ForEach(SettingsValues.sampleRates, id: \.self) { Text(SettingsValues.rateLabel($0)).tag($0) }
                }
                LabeledContent("Wait for the page to settle") {
                    Stepper(value: $values.settle, in: 0.2...1.5, step: 0.1) { Text(String(format: "%.1f s", values.settle)) }
                }
                Picker("Count a change after", selection: $values.requiredReads) {
                    Text("1 read (fastest)").tag(1)
                    Text("2 agreeing reads").tag(2)
                    Text("3 agreeing reads (safest)").tag(3)
                }
                LabeledContent("Model reading for other changes") {
                    Stepper(value: $values.modelInterval, in: 10...300, step: 10) { Text("at most every \(Int(values.modelInterval)) s") }
                }
                LabeledContent("Full check") {
                    Stepper(value: $values.heartbeat, in: 30...600, step: 30) { Text("every \(Int(values.heartbeat)) s") }
                }
            } header: {
                Text("Noticing changes")
            } footer: {
                footer("Relay only works when the window's pixels change. Every changed frame's text is logged, and lines that clearly matter (a failure, a warning, a finished task) are reported at once. The model reads the whole window, learns where the key facts are, and reads again when the page changes a lot, to confirm a text change, and at the full check.")
            }

            Section {
                Picker("You usually watch from", selection: $values.viewingDistance) {
                    ForEach(GlanceSizing.Distance.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                LabeledContent("Text size") {
                    Stepper(value: $values.textScale, in: 0.8...1.6, step: 0.1) { Text(String(format: "%.0f%%", values.textScale * 100)) }
                }
            } header: {
                Text("Display")
            } footer: {
                footer("The large view sizes its text so it can be read at a glance from this distance (capital letters about 20 minutes of arc tall; the main change twice that). Text size scales every Relay screen.")
            }

            Section {
                Picker("Show changes from", selection: $values.lookback) {
                    ForEach(Lookback.presets, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Show", selection: $values.minImportance) {
                    Text("All changes").tag(Importance.normal)
                    Text("Important and action only").tag(Importance.important)
                    Text("Action needed only").tag(Importance.action)
                }
                Toggle("Keep the window updating while away", isOn: $values.keepWindowLive)
                Picker("Notify me while away", selection: $values.notifyLevel) {
                    Text("Needs action").tag(Importance?.some(.action))
                    Text("Important and needs action").tag(Importance?.some(.important))
                    Text("Never").tag(Importance?.none)
                }
            } header: {
                Text("Large view")
            } footer: {
                footer("Every change is still saved in the session; these settings only filter the large view. Browsers and apps like Claude stop drawing a window that is completely covered, so the large view leaves a thin strip of it uncovered; turn this off only if the window keeps updating anyway.")
            }

            Section("Permissions") {
                permissionRow(status.screenAllowed, "Screen Recording lets Relay capture the chosen window.", pane: "Privacy_ScreenCapture")
                permissionRow(status.cameraAllowed, "Camera is used on this Mac only, for automatic switching. Frames are never saved.",
                              pane: "Privacy_Camera")
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .relayScreen()
    }

    private func footer(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func permissionRow(_ granted: Bool, _ text: String, pane: String) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(granted ? Color.green : Color.secondary)
                .accessibilityLabel(granted ? "Allowed" : "Not allowed")
            Text(text)
            Spacer()
            Button(granted ? "Open" : "Allow…") { actions.openPrivacy(pane) }
        }
    }
}
