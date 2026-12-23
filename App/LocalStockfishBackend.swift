import Foundation

/// Stockfish 11, running inside the app process.
///
/// iOS forbids spawning helpers, so the unmodified UCI loop is booted on a background thread
/// with its stdin/stdout redirected onto a socketpair (see `CSBridge.cpp`), and this type
/// speaks UCI over that pair. Zero network calls, zero API keys, zero cloud fallbacks.
final class LocalStockfishBackend: EngineBackend, @unchecked Sendable {
    static let depthDefaultsKey = "snse.stockfish.depth"
    static let minDepth = 8
    static let maxDepth = 18
    static let defaultDepth = 14

    /// One engine for the whole app. Booting is expensive and the search state is not
    /// per-caller, so a fresh instance per query would pay the boot cost every time.
    static let shared = LocalStockfishBackend(depth: storedDepth)

    static var storedDepth: Int {
        let saved = UserDefaults.standard.integer(forKey: depthDefaultsKey)
        if saved == 0 { return defaultDepth }
        return min(maxDepth, max(minDepth, saved))
    }

    var currentDepth: Int {
        lock.lock(); defer { lock.unlock() }
        return depth
    }

    func setDepth(_ newDepth: Int) {
        let clamped = min(Self.maxDepth, max(Self.minDepth, newDepth))
        lock.lock()
        depth = clamped
        lock.unlock()
        UserDefaults.standard.set(clamped, forKey: Self.depthDefaultsKey)
    }

    var name: String {
        "stockfish 11 · d\(currentDepth)"
    }

    private var depth: Int
    private let queue = DispatchQueue(label: "snse.stockfish", qos: .userInitiated)
    private var started = false
    private let lock = NSLock()

    init(depth: Int = LocalStockfishBackend.defaultDepth) {
        self.depth = min(Self.maxDepth, max(Self.minDepth, depth))
    }

    // MARK: - EngineBackend

    func evaluate(
        fen: String,
        transport: any EngineTransport = URLSessionTransport()
    ) async throws -> EngineMove {
        let activeDepth = currentDepth
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    continuation.resume(returning: try self.search(fen: fen, depth: activeDepth))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Starts the engine now rather than on the first screenshot.
    func warmUp() {
        queue.async { [weak self] in
            guard let self else { return }
            _ = try? self.boot()
        }
    }

    /// True once the engine has answered `uci` and is still running.
    var isReady: Bool {
        lock.lock(); defer { lock.unlock() }
        return started && cs_engine_is_running() == 1
    }

    // MARK: - UCI

    private func search(fen: String, depth searchDepth: Int) throws -> EngineMove {
        try boot()

        try send("position fen \(fen)")
        try send("go depth \(searchDepth)")

        var evalText = "+0.00"
        var principalVariation = ""
        var reachedDepth = searchDepth
        // Give deeper searches slightly more headroom while staying responsive on device.
        let timeoutSeconds: TimeInterval = searchDepth >= 16 ? 20 : 12
        let deadline = Date().addingTimeInterval(timeoutSeconds)

        while Date() < deadline {
            let line = try readLine(timeout: 240, until: deadline)
            if line.hasPrefix("bestmove") {
                let parts = line.split(separator: " ").map(String.init)
                guard let best = parts.dropFirst().first, best != "(none)" else {
                    throw EngineError.noMove
                }
                return EngineMove(
                    uci: best,
                    principalVariation: principalVariation,
                    evalText: evalText,
                    provenance: "stockfish 11 · d\(reachedDepth)"
                )
            }
            if line.hasPrefix("info"), line.contains(" pv ") {
                if let parsed = Self.parseInfo(line) {
                    evalText = parsed.eval
                    principalVariation = parsed.pv
                    if let d = parsed.depth { reachedDepth = d }
                }
            }
        }

        // Timed out: tell Stockfish to stop so it does not stay stuck searching into the next query.
        _ = try? send("stop")
        let drainDeadline = Date().addingTimeInterval(2.0)
        var lastBest: String?
        while Date() < drainDeadline {
            if let line = try? readLine(timeout: 200, until: drainDeadline), line.hasPrefix("bestmove") {
                let parts = line.split(separator: " ").map(String.init)
                if let best = parts.dropFirst().first, best != "(none)" {
                    lastBest = best
                }
                break
            }
        }
        if let best = lastBest {
            return EngineMove(
                uci: best,
                principalVariation: principalVariation,
                evalText: evalText,
                provenance: "stockfish 11 · d\(reachedDepth)"
            )
        }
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
            let line = try readLine(timeout: 2000, until: Date().addingTimeInterval(20))
            if line == "uciok" { break }
        }
        // One search thread keeps the phone cool and avoids contention with UI / Vision.
        try send("setoption name Threads value 1")
        try send("setoption name Hash value 32")
        try send("isready")
        while true {
            let line = try readLine(timeout: 2000, until: Date().addingTimeInterval(20))
            if line == "readyok" { break }
        }
        started = true
    }

    private func send(_ command: String) throws {
        let status = command.withCString { cs_engine_send($0) }
        guard status == 0 else { throw EngineError.transport }
    }

    private func readLine(timeout: Int32, until deadline: Date) throws -> String {
        var buffer = [CChar](repeating: 0, count: 8192)
        while Date() < deadline {
            let status = cs_engine_read_line(&buffer, Int32(buffer.count), timeout)
            if status == 1 { return String(cString: buffer) }
            if status < 0 { throw EngineError.transport }
        }
        throw EngineError.transport
    }

    /// `info depth 14 seldepth 20 score cp 24 nodes ... pv e2e4 e7e5 ...`
    static func parseInfo(_ line: String) -> (eval: String, pv: String, depth: Int?)? {
        let tokens = line.split(separator: " ").map(String.init)
        var evalText: String?
        var pv = ""
        var depth: Int?

        for (index, token) in tokens.enumerated() {
            if token == "depth", index + 1 < tokens.count, let value = Int(tokens[index + 1]) {
                depth = value
            }
            if token == "cp", index + 1 < tokens.count, let value = Int(tokens[index + 1]) {
                let pawns = Double(value) / 100
                evalText = String(format: "%+.2f", pawns)
            }
            if token == "mate", index + 1 < tokens.count, let value = Int(tokens[index + 1]) {
                evalText = value >= 0 ? "#\(value)" : "-#\(abs(value))"
            }
            if token == "pv" {
                pv = tokens[(index + 1)...].joined(separator: " ")
                break
            }
        }
        guard let evalText else { return nil }
        return (evalText, pv, depth)
    }
}
