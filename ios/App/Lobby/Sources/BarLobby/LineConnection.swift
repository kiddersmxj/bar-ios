import Foundation
import Network

/// One TCP connection that reads and writes lines (the Spring lobby protocol's framing:
/// UTF-8, one command per line ending in "\n"). Lines arrive in order on `lines`, which
/// finishes when the connection drops.
final class LineConnection: @unchecked Sendable {
    let lines: AsyncStream<String>
    private let continuation: AsyncStream<String>.Continuation
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "bar.lobby.connection")
    private var buffer = Data()
    private var ready = false
    private var startWaiter: CheckedContinuation<Void, Error>?

    init(host: String, port: Int) {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 15
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: UInt16(port)) ?? 8200,
                                  using: NWParameters(tls: nil, tcp: tcp))
        (lines, continuation) = AsyncStream.makeStream(of: String.self)
    }

    /// Connects; throws when the lobby cannot be reached (no network, host down).
    func start(timeout: Double = 15) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            queue.async {
                self.startWaiter = c
                self.connection.stateUpdateHandler = { [weak self] state in self?.stateChanged(state) }
                self.connection.start(queue: self.queue)
                self.queue.asyncAfter(deadline: .now() + timeout) {
                    self.finishStart(LobbyError.refused("The lobby did not answer"))
                }
            }
        }
    }

    func send(_ line: String) {
        connection.send(content: Data((line + "\n").utf8), completion: .contentProcessed { [weak self] error in
            if error != nil { self?.close() }
        })
    }

    func close() {
        queue.async {
            self.finishStart(LobbyError.refused("Connection closed"))
            self.connection.cancel()
            self.continuation.finish()
        }
    }

    // On `queue` from here.

    private func stateChanged(_ state: NWConnection.State) {
        switch state {
        case .ready:
            ready = true
            finishStart(nil)
            receive()
        case .waiting(let e), .failed(let e):
            finishStart(LobbyError.refused("Lobby out of reach: \(e.localizedDescription)"))
            connection.cancel()
            continuation.finish()
        case .cancelled:
            finishStart(LobbyError.refused("Connection closed"))
            continuation.finish()
        default:
            break
        }
    }

    private func finishStart(_ error: Error?) {
        guard let w = startWaiter else { return }
        startWaiter = nil
        if let error { w.resume(throwing: error) } else { w.resume() }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.buffer.append(data)
                while let nl = self.buffer.firstIndex(of: 0x0A) {
                    var raw = self.buffer[self.buffer.startIndex..<nl]
                    if raw.last == 0x0D { raw = raw.dropLast() }
                    self.continuation.yield(String(decoding: raw, as: UTF8.self))
                    self.buffer.removeSubrange(self.buffer.startIndex...nl)
                }
            }
            if done || error != nil {
                self.connection.cancel()
                self.continuation.finish()
            } else {
                self.receive()
            }
        }
    }
}
