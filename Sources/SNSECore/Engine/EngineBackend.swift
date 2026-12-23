import Foundation

public enum EngineError: Error, CustomStringConvertible, Equatable {
    case transport
    case notCached
    case badResponse(Int)
    case noMove
    case allBackendsFailed([String])

    public var description: String {
        switch self {
        case .transport: return "network error"
        case .notCached: return "position not in this backend's cache"
        case let .badResponse(code): return "backend responded \(code)"
        case .noMove: return "backend returned no move"
        case let .allBackendsFailed(reasons):
            return "no engine available (" + reasons.joined(separator: "; ") + ")"
        }
    }
}

/// Seam for testing: the real one is `URLSession`, the test one is a dictionary.
public protocol EngineTransport: Sendable {
    func get(_ url: URL) async throws -> (Data, Int)
    /// Default implementation exists so a GET-only test double still satisfies the protocol.
    func post(_ url: URL, body: Data?, headers: [String: String]) async throws -> (Data, Int)
}

public extension EngineTransport {
    func post(_ url: URL, body: Data?, headers: [String: String]) async throws -> (Data, Int) {
        throw EngineError.transport
    }
}

public struct URLSessionTransport: EngineTransport {
    public init() {}

    public func get(_ url: URL) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 6
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? -1
        return (data, code)
    }

    public func post(_ url: URL, body: Data?, headers: [String: String]) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = 8
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? -1
        return (data, code)
    }
}

public protocol EngineBackend: Sendable {
    var name: String { get }
    func evaluate(fen: String, transport: any EngineTransport) async throws -> EngineMove
}

/// Where the app registers an engine that only exists inside the app process.
///
/// Core cannot reference the Stockfish bridge (it is compiled into the app and the widget
/// must stay engine-free), so the app hands its local backend over at launch and the chain
/// prefers it.
public enum EngineRegistry {
    private final class Box: @unchecked Sendable {
        var backend: (any EngineBackend)?
    }

    private static let box = Box()
    private static let lock = NSLock()

    public static func registerLocal(_ backend: any EngineBackend) {
        lock.lock(); defer { lock.unlock() }
        box.backend = backend
    }

    public static var localBackend: (any EngineBackend)? {
        lock.lock(); defer { lock.unlock() }
        return box.backend
    }
}

/// Local-only engine chain.
///
/// Always runs the registered on-device Stockfish engine with zero network calls or cloud
/// fallbacks. If no local engine is registered, it fails loudly instead of silently calling
/// an external service.
public struct EngineChain: Sendable {
    public let backends: [any EngineBackend]

    public init(backends: [any EngineBackend]) {
        self.backends = backends
    }

    public static var `default`: EngineChain {
        if let local = EngineRegistry.localBackend {
            return EngineChain(backends: [local])
        }
        return EngineChain(backends: [])
    }

    public func bestMove(
        fen: String,
        transport: any EngineTransport = URLSessionTransport()
    ) async throws -> EngineMove {
        guard !backends.isEmpty else {
            throw EngineError.allBackendsFailed(["local Stockfish engine is not available"])
        }
        var reasons: [String] = []
        for backend in backends {
            do {
                return try await backend.evaluate(fen: fen, transport: transport)
            } catch {
                reasons.append("\(backend.name): \(error)")
            }
        }
        throw EngineError.allBackendsFailed(reasons)
    }
}
