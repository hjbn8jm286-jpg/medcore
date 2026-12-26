import Foundation
import Network
import MedCoreCore

/// Queue-confined, five-minute, IPv4 loopback-only listener. Never binds to LAN.
final class GoogleLoopbackReceiver: @unchecked Sendable {
    private final class Buffer: @unchecked Sendable { var bytes = Data() }
    private let queue = DispatchQueue(label: "app.medcore.google-loopback")
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var ready: CheckedContinuation<URL, Error>?
    private var completion: CheckedContinuation<String, Error>?
    private var redirect: URL?
    private var state = ""
    private var stopped = false

    func start() async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [weak self] in
                    guard let self, !self.stopped else { continuation.resume(throwing: CancellationError()); return }
                    self.ready = continuation
                    do {
                        let parameters = NWParameters.tcp
                        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
                        let listener = try NWListener(using: parameters)
                        self.listener = listener
                        listener.stateUpdateHandler = { [weak self, weak listener] status in
                            guard let self, !self.stopped else { return }
                            if case .ready = status, let port = listener?.port,
                               let url = URL(string: "http://127.0.0.1:\(port.rawValue)/") {
                                self.redirect = url
                                self.ready?.resume(returning: url); self.ready = nil
                            } else if case .failed(let error) = status { self.finish(error) }
                        }
                        listener.newConnectionHandler = { [weak self] connection in
                            guard let self, !self.stopped, self.connections.count < 4 else { connection.cancel(); return }
                            self.connections[ObjectIdentifier(connection)] = connection
                            connection.stateUpdateHandler = { [weak self, weak connection] status in
                                if case .cancelled = status, let connection { self?.connections.removeValue(forKey: ObjectIdentifier(connection)) }
                                if case .failed = status, let connection { self?.connections.removeValue(forKey: ObjectIdentifier(connection)) }
                            }
                            connection.start(queue: self.queue)
                            self.queue.asyncAfter(deadline: .now() + 5) { [weak connection] in connection?.cancel() }
                            self.read(connection, buffer: Buffer())
                        }
                        listener.start(queue: self.queue)
                        self.queue.asyncAfter(deadline: .now() + 300) { self.finish(URLError(.timedOut)) }
                    } catch { self.finish(error) }
                }
            }
        } onCancel: { self.stop() }
    }

    func code(state: String, openBrowser: @escaping @MainActor @Sendable () -> Bool) async throws -> String {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    guard !self.stopped, self.redirect != nil, self.completion == nil else {
                        continuation.resume(throwing: CancellationError()); return
                    }
                    self.state = state; self.completion = continuation
                    Task { @MainActor in
                        if !openBrowser() { self.stop() }
                    }
                }
            }
        } onCancel: { self.stop() }
    }

    func stop() { queue.async { self.finish(CancellationError()) } }

    private func finish(_ error: Error) {
        guard !stopped else { return }; stopped = true
        ready?.resume(throwing: error); ready = nil
        completion?.resume(throwing: error); completion = nil
        listener?.cancel(); listener = nil
        connections.values.forEach { $0.cancel() }; connections.removeAll()
    }

    private func reply(_ connection: NWConnection, status: String, message: String) {
        let headers = "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'none'; frame-ancestors 'none'\r\nConnection: close\r\nContent-Length: \(message.utf8.count)\r\n\r\n"
        connection.send(content: Data((headers + message).utf8), completion: .contentProcessed { _ in connection.cancel() })
    }

    private func read(_ connection: NWConnection, buffer: Buffer) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, done, error in
            guard !self.stopped, error == nil, let data, !data.isEmpty else { connection.cancel(); return }
            buffer.bytes.append(data)
            guard buffer.bytes.count <= 8192 else { connection.cancel(); return }
            guard let end = buffer.bytes.range(of: Data("\r\n\r\n".utf8)) else {
                if done { connection.cancel() } else { self.read(connection, buffer: buffer) }; return
            }
            guard let headers = String(data: buffer.bytes[..<end.lowerBound], encoding: .utf8),
                  let redirect = self.redirect, self.completion != nil else { connection.cancel(); return }
            let lines = headers.components(separatedBy: "\r\n")
            let request = lines[0].split(separator: " ")
            let hosts = lines.dropFirst().filter { $0.lowercased().hasPrefix("host:") }
            guard request.count == 3, request[0] == "GET", request[2] == "HTTP/1.1",
                  request[1].hasPrefix("/?"), hosts.count == 1,
                  hosts[0].dropFirst(5).trimmingCharacters(in: .whitespaces) == "127.0.0.1:\(redirect.port!)",
                  let callback = URL(string: "http://127.0.0.1:\(redirect.port!)" + String(request[1])) else {
                self.reply(connection, status: "400 Bad Request", message: "Invalid callback."); return
            }
            do {
                let code = try GoogleOAuthProtocol.authorizationCode(callback: callback, redirect: redirect, state: self.state)
                self.reply(connection, status: "200 OK", message: "Return to MedCore to finish signing in. You may close this tab.")
                self.completion?.resume(returning: code); self.completion = nil
                // Keep only this response alive long enough to flush; close listener immediately.
                self.connections.removeValue(forKey: ObjectIdentifier(connection))
                self.finish(CancellationError())
            } catch GoogleOAuthProtocol.Failure.denied {
                self.reply(connection, status: "200 OK", message: "Sign-in cancelled. Return to MedCore.")
                self.connections.removeValue(forKey: ObjectIdentifier(connection))
                self.finish(GoogleOAuthProtocol.Failure.denied)
            } catch {
                // Unsolicited requests must not cancel a legitimate pending sign-in.
                self.reply(connection, status: "400 Bad Request", message: "Invalid callback.")
            }
        }
    }
}
