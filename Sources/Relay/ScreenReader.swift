import Foundation
import RelayCore

/// Sends one screenshot to the chosen model and returns what it saw.
enum ScreenReader {
    static func observe(jpeg: Data, windowTitle: String, focus: String, previous: Snapshot?, recent: [String] = [],
                        screen: [String] = [],
                        backend: ReadingBackend, model: String, apiKey: String?) async throws -> ScreenObservation {
        let title = focus.isEmpty ? windowTitle : "\(windowTitle)\nThe person cares most about: \(focus)"
        switch backend {
        case .local:
            let body = try LocalReading.requestBody(jpeg: jpeg, windowTitle: title, previous: previous, recent: recent, screen: screen, model: model)
            let data: Data, response: URLResponse
            do {
                (data, response) = try await URLSession.shared.data(for: LocalReading.request(body: body))
            } catch let error as URLError where error.code == .cannotConnectToHost || error.code == .networkConnectionLost {
                throw ScreenReadingError.localUnavailable
            }
            return try LocalReading.parse(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data, model: model)
        case .claude:
            let body = try ScreenReading.requestBody(jpeg: jpeg, windowTitle: title, previous: previous, recent: recent, screen: screen, model: model)
            let (data, response) = try await URLSession.shared.data(for: ScreenReading.request(body: body, apiKey: apiKey ?? ""))
            return try ScreenReading.parse(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data)
        }
    }

    /// Checks that Ollama is running and the model is installed. Returns a problem, or nil when ready.
    static func checkLocal(model: String) async -> String? {
        let url = LocalReading.baseURL.appendingPathComponent("api/tags")
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let installed = LocalReading.installedModels(from: data)
        else { return ScreenReadingError.localUnavailable.localizedDescription }
        let wanted = model.contains(":") ? model : model + ":latest"
        return installed.contains(wanted) ? nil : ScreenReadingError.localModelMissing(model).localizedDescription
    }
}
