import Foundation
import Network

/// Tiny loopback HTTP/JSON receiver (`127.0.0.1:47831`) using Apple's Network framework.
///
/// Receives real-time best-move JSON payloads from `SNSEBroadcast` without needing
/// an App Group entitlement and updates the Dynamic Island Live Activity directly.
final class LiveBridgeServer: @unchecked Sendable {
    static let shared = LiveBridgeServer()
    static let port: UInt16 = 47831

    private var listener: NWListener?
    private var isReady = false
    private let queue = DispatchQueue(label: "ai.snse.bridge.server", qos: .userInitiated)

    struct Payload: Codable {
        let uci: String
        let san: String
        let evalText: String
        let pv: String
        let plainOrder: String
        let plainReason: String
        let pieceSymbol: String
    }

    func start() {
        ensureRunning()
    }

    /// Starts the loopback listener if it is missing, failed, or cancelled (e.g. after iOS background suspension).
    func ensureRunning() {
        queue.async { [weak self] in
            guard let self else { return }
            if let existing = self.listener {
                if self.isReady { return }
                switch existing.state {
                case .setup, .waiting, .ready:
                    return
                case .failed, .cancelled:
                    existing.cancel()
                    self.listener = nil
                    self.isReady = false
                @unknown default:
                    break
                }
            }
            self.startLocked()
        }
    }

    private func startLocked() {
        guard let nwPort = NWEndpoint.Port(rawValue: Self.port) else { return }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: nwPort)

        do {
            let listener = try NWListener(using: params)
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.isReady = true
                case .failed, .cancelled:
                    self.isReady = false
                    if self.listener === listener {
                        self.listener = nil
                    }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] conn in
                self?.handle(conn)
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            self.isReady = false
            self.listener = nil
        }
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        receiveAll(conn, accumulated: Data())
    }

    private func receiveAll(_ conn: NWConnection, accumulated: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, _ in
            guard let self else { conn.cancel(); return }
            var buffer = accumulated
            if let data { buffer.append(data) }

            if let text = String(data: buffer, encoding: .utf8),
               let range = text.range(of: "\r\n\r\n") {
                let bodyString = String(text[range.upperBound...])
                if let bodyData = bodyString.data(using: .utf8),
                   let payload = try? JSONDecoder().decode(Payload.self, from: bodyData) {
                    let move = EngineMove(
                        uci: payload.uci,
                        san: payload.san.isEmpty ? payload.plainOrder : payload.san,
                        principalVariation: payload.pv,
                        evalText: payload.evalText,
                        provenance: "SF11 LIVE"
                    )
                    Task {
                        await MainActor.run {
                            LivePiPController.shared.update(
                                move: move.displayMove,
                                uci: payload.uci,
                                evalText: payload.evalText
                            )
                        }
                        await LiveActivityController.ensureRunning()
                        await LiveActivityController.update(
                            move,
                            why: payload.plainReason,
                            trusted: true,
                            playerEval: payload.evalText,
                            pieceSymbol: payload.pieceSymbol,
                            tip: payload.plainOrder
                        )
                    }
                    let response = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nOK"
                    conn.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                        conn.cancel()
                    })
                    return
                }
            }

            if isComplete || buffer.count > 32768 {
                conn.cancel()
            } else {
                self.receiveAll(conn, accumulated: buffer)
            }
        }
    }
}
