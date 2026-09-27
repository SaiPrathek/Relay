import Foundation
import Network

/// Receives the demo dashboards' scenario events on 127.0.0.1, so the study log has the
/// ground truth (when each key event happened) without the researcher typing it.
///
/// The dashboards POST JSON such as `{"kind":"scenario-event","page":"flights",
/// "variant":"A","step":2,"field":"Gate","value":"B18","importance":"important"}` to
/// http://127.0.0.1:47518/event. Only the loopback interface is used; nothing leaves the Mac.
final class StudyBridge: @unchecked Sendable {
    static let port: NWEndpoint.Port = 47518
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "edu.cse518.relay.bridge")
    /// Called on the main thread with the event's kind and its JSON.
    var onEvent: (@MainActor (String, String) -> Void)?

    func start() {
        guard listener == nil else { return }
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: Self.port)
        do {
            let listener = try NWListener(using: params)
            listener.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
            listener.stateUpdateHandler = { state in
                if case let .failed(error) = state { Diagnostics.log("study bridge failed: \(error)") }
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            Diagnostics.log("study bridge could not start: \(error)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    /// Reads until the headers and the declared body have arrived.
    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let request = HTTPRequest(buffer) {
                self.respond(to: request, on: connection)
            } else if done || error != nil || buffer.count > 262_144 {
                connection.cancel()
            } else {
                self.receive(connection, buffer: buffer)
            }
        }
    }

    private func respond(to request: HTTPRequest, on connection: NWConnection) {
        let cors = "Access-Control-Allow-Origin: *\r\nAccess-Control-Allow-Methods: POST, OPTIONS\r\nAccess-Control-Allow-Headers: Content-Type\r\nAccess-Control-Allow-Private-Network: true\r\n"
        var status = "204 No Content"
        if request.method == "POST", request.path == "/event" {
            if let object = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
               let kind = object["kind"] as? String, kind.hasPrefix("scenario") {
                let detail = String(decoding: request.body, as: UTF8.self)
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated { self?.onEvent?(kind, detail) }
                }
            } else {
                status = "400 Bad Request"
            }
        } else if request.method != "OPTIONS" {
            status = "404 Not Found"
        }
        let response = "HTTP/1.1 \(status)\r\n\(cors)Content-Length: 0\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }
}

/// The parts of an HTTP/1.1 request the bridge needs; nil until it is complete.
struct HTTPRequest {
    var method: String
    var path: String
    var body: Data

    init?(_ data: Data) {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = head.first?.split(separator: " ") ?? []
        guard first.count >= 2 else { return nil }
        method = String(first[0])
        path = String(first[1])
        let length = head.dropFirst().compactMap { line -> Int? in
            let parts = line.split(separator: ":", maxSplits: 1)
            return parts.count == 2 && parts[0].lowercased() == "content-length"
                ? Int(parts[1].trimmingCharacters(in: .whitespaces)) : nil
        }.first ?? 0
        let bodyStart = end.upperBound
        guard data.count - bodyStart >= length else { return nil }
        body = data[bodyStart..<(bodyStart + length)]
    }
}
