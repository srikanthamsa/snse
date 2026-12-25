import Foundation

/// Memory-lean Stockfish 11 runner for the ReplayKit Broadcast Upload Extension.
///
/// iOS enforces a ~50 MB RAM ceiling on broadcast extensions, so Hash is capped at 4 MB
/// with 1 thread and depth 8 / 75 ms cap — fast, accurate, and well within the limit.
final class BroadcastStockfish: @unchecked Sendable {
    static let shared = BroadcastStockfish(depth: 8, maxMoveTimeMs: 75)

    private let depth: Int
    private let maxMoveTimeMs: Int
    private let queue = DispatchQueue(label: "ai.snse.broadcast.sf", qos: .userInteractive)
    private var started = false
    private let lock = NSLock()

    init(depth: Int = 8, maxMoveTimeMs: Int = 75) {
        self.depth = depth
        self.maxMoveTimeMs = maxMoveTimeMs
    }

    func warmUp() {
        queue.async { [weak self] in
            guard let self else { return }
            _ = try? self.boot()
        }
    }

    func evaluate(fen: String) -> EngineMove? {
        queue.sync {
            try? self.search(fen: fen)
        }
    }

    private func search(fen: String) throws -> EngineMove {
        try boot()
        try send("position fen \(fen)")
        try send("go depth \(depth) movetime \(maxMoveTimeMs)")

        var evalText = "+0.00"
        var pv = ""
        let deadline = Date().addingTimeInterval(1.5)

        while Date() < deadline {
            let line = try readLine(timeout: 50, until: deadline)
            if line.hasPrefix("bestmove") {
                let parts = line.split(separator: " ").map(String.init)
                guard let best = parts.dropFirst().first, best != "(none)" else {
                    throw EngineError.noMove
                }
                return EngineMove(
                    uci: best,
                    principalVariation: pv,
                    evalText: evalText,
                    provenance: "SF11 · d\(depth)"
                )
            }
            if line.hasPrefix("info"), line.contains(" pv ") {
                if let parsed = Self.parseInfo(line) {
                    evalText = parsed.eval
                    pv = parsed.pv
                }
            }
        }
        _ = try? send("stop")
        throw EngineError.transport
    }

    private func boot() throws {
        lock.lock()
        defer { lock.unlock() }
        if started && cs_engine_is_running() == 1 { return }
        started = false

        guard cs_engine_start() == 0 else { throw EngineError.transport }
        try send("uci")
        while true {
            let line = try readLine(timeout: 1500, until: Date().addingTimeInterval(10))
            if line == "uciok" { break }
        }
        try send("setoption name Threads value 1")
        try send("setoption name Hash value 2")
        try send("isready")
        while true {
            let line = try readLine(timeout: 1500, until: Date().addingTimeInterval(10))
            if line == "readyok" { break }
        }
        started = true
    }

    private func send(_ command: String) throws {
        let status = command.withCString { cs_engine_send($0) }
        guard status == 0 else { throw EngineError.transport }
    }

    private func readLine(timeout: Int32, until deadline: Date) throws -> String {
        var buffer = [CChar](repeating: 0, count: 4096)
        while Date() < deadline {
            let status = cs_engine_read_line(&buffer, Int32(buffer.count), timeout)
            if status == 1 { return String(cString: buffer) }
            if status < 0 { throw EngineError.transport }
        }
        throw EngineError.transport
    }

    private static func parseInfo(_ line: String) -> (eval: String, pv: String)? {
        let tokens = line.split(separator: " ").map(String.init)
        var evalText: String?
        var pv = ""
        for (i, token) in tokens.enumerated() {
            if token == "cp", i + 1 < tokens.count, let v = Int(tokens[i + 1]) {
                evalText = String(format: "%+.2f", Double(v) / 100.0)
            } else if token == "mate", i + 1 < tokens.count, let v = Int(tokens[i + 1]) {
                evalText = v >= 0 ? "#\(v)" : "-#\(abs(v))"
            } else if token == "pv" {
                pv = tokens[(i + 1)...].joined(separator: " ")
                break
            }
        }
        guard let evalText else { return nil }
        return (evalText, pv)
    }
}
