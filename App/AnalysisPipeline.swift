import Foundation

/// Pure local pipeline: read board -> track history -> ask on-device Stockfish.
///
/// Zero AI calls, zero cloud engine fallbacks, zero network traffic.
enum AnalysisPipeline {
    /// Shared across calls so a screenshot of the same position at the same depth is instant.
    private static let cache = EngineCache(capacity: 128)

    static func clearEngineCache() async {
        await cache.clear()
    }

    struct Outcome: Sendable {
        /// Position that was actually analysed (after tracking).
        let fen: String
        /// Raw read, before tracking.
        let readFEN: String
        let rectangle: BoardRect
        let trusted: Bool
        /// e.g. "detected e4" or "board did not match play — resynced".
        let trackingNote: String
        let move: EngineMove?
        let failure: String?
        /// Short deterministic offline description (no AI).
        let why: String
        /// Position and move as rules objects.
        let position: ChessPosition
        let explainedMove: Move?
        /// Engine eval re-signed for the side to move so positive always means better for you.
        let playerEval: String
        /// Unicode glyph of the piece that moves, for the Island badge.
        let pieceSymbol: String
        /// Short bounded tip for the Dynamic Island.
        let tip: String
        /// Which board profile matched (e.g. "TakeTakeTake", "Lichess", "Brown / Wood").
        let boardProfileName: String
        /// Where the time went, e.g. "read 28 · track 1 · sf 96 · total 125 ms".
        let timings: String
    }

    // MARK: - Direct Position Analysis (interactive board)

    /// Runs local Stockfish directly on a FEN (used when user taps moves on the board).
    static func analyzePosition(fen: String) async throws -> Outcome {
        let start = Date()
        guard let position = ChessPosition(fen: fen) else {
            throw BoardError.unreadableImage
        }
        let depth = LocalStockfishBackend.shared.currentDepth
        var move = try await cache.value(
            for: position.fen,
            cacheKey: "d\(depth)|\(position.fen)",
            chain: .default
        )
        var resolved: Move?
        if let engineMove = position.move(uci: move.uci) {
            resolved = engineMove
            move.san = SAN.san(for: engineMove, in: position)
            let pv = move.principalVariationSAN(from: position)
            if !pv.isEmpty {
                move = EngineMove(
                    uci: move.uci,
                    san: move.san,
                    principalVariation: pv,
                    evalText: move.evalText,
                    provenance: move.provenance
                )
            }
        }
        let why = resolved.map {
            MoveExplainer.explain(move: $0, in: position, evalText: move.evalText)
        } ?? ""
        let tip = resolved.map {
            MoveExplainer.islandTip(move: $0, in: position, evalText: move.evalText)
        } ?? ""
        let pieceSymbol = resolved.map { piece -> String in
            if case let .piece(kind, color) = position.board[piece.from] {
                return MoveExplainer.symbol(for: kind, color: color)
            }
            return ""
        } ?? ""
        let elapsed = Int((Date().timeIntervalSince(start) * 1000).rounded())
        return Outcome(
            fen: position.fen,
            readFEN: position.fen,
            rectangle: BoardRect(x: 0, y: 0, width: 0, height: 0),
            trusted: true,
            trackingNote: position.sideToMove == .white ? "White to move" : "Black to move",
            move: move,
            failure: nil,
            why: why,
            position: position,
            explainedMove: resolved,
            playerEval: position.sideToMove == .black ? flippedEvaluation(move.evalText) : move.evalText,
            pieceSymbol: pieceSymbol,
            tip: tip,
            boardProfileName: "",
            timings: "sf \(elapsed) ms"
        )
    }

    // MARK: - Screenshot Analyse

    static func analyze(
        imageData: Data,
        store: CalibrationStore = CalibrationStore()
    ) async throws -> Outcome {
        guard let image = PixelImage(data: imageData) else {
            throw BoardError.unreadableImage
        }
        return try await analyze(image: image, store: store)
    }

    static func analyze(
        image: PixelImage,
        store: CalibrationStore = CalibrationStore()
    ) async throws -> Outcome {
        let profiles = store.loadProfiles()
        let readStart = Date()

        // 1. Try every saved board profile so switching between TakeTakeTake, chess.com,
        //    and lichess works automatically without re-calibrating each time.
        var matched: (read: BoardRead, name: String)?
        var lastError: Error?

        for profile in profiles {
            do {
                let candidate = try BoardReader.read(image: image, book: profile.book, rect: profile.rect)
                if candidate.isTrustworthy {
                    matched = (candidate, profile.name)
                    break
                }
                // Keep a trustworthy-minus-scale match for auto-heal if nothing else matches.
                if matched == nil && candidate.scaleMismatch {
                    matched = (candidate, profile.name)
                }
            } catch {
                lastError = error
            }
        }

        // 2. Try built-in Lichess template book (zero calibration needed for standard Lichess).
        if matched == nil {
            if let candidate = try? BoardReader.read(image: image, book: .lichess, rect: nil),
               candidate.isTrustworthy {
                matched = (candidate, "Lichess")
            }
        }

        // 3. If no profile matched and this frame is a starting position, auto-learn & save it.
        var read: BoardRead
        var profileName: String
        if let found = matched {
            read = found.read
            profileName = found.name
        } else if let relearned = try? relearn(from: image, store: store) {
            read = relearned.read
            profileName = relearned.name
        } else {
            if let first = profiles.first {
                Diagnostics.record(image: image, reason: "no-profile-match", book: first.book,
                                   rectOverride: first.rect)
                throw lastError ?? BoardError.differentBoard(
                    calibrated: first.name,
                    found: "this frame"
                )
            }
            throw BoardError.notCalibrated
        }

        let readMs = Date().timeIntervalSince(readStart)

        if read.scaleMismatch, let healed = try? autoHeal(from: image, store: store) {
            read = healed
        }

        guard read.isTrustworthy else {
            if let first = profiles.first {
                Diagnostics.record(image: image, reason: "rejected-read", book: first.book,
                                   rectOverride: read.rect)
            }
            let position = store.trackedFEN.flatMap(PositionTracker.init(fen:))?.position
                ?? PositionTracker().position
            return Outcome(
                fen: read.fen,
                readFEN: read.fen,
                rectangle: read.rect,
                trusted: false,
                trackingNote: "",
                move: nil,
                failure: read.scaleMismatch
                    ? "This frame is \(Int(read.squareSize)) px per square, but templates were learned at \(Int(read.bookSquareSize ?? 0)) px. Recalibrate from this view."
                    : "Low-confidence read (shape distance \(read.worstShapeDistance), colour margin \(String(format: "%.2f", read.minColorMargin))).",
                why: "",
                position: position,
                explainedMove: nil,
                playerEval: "",
                pieceSymbol: "",
                tip: "",
                boardProfileName: profileName,
                timings: ""
            )
        }

        // History supplies side-to-move, castling rights, en passant.
        let trackStart = Date()
        var tracker = store.trackedFEN.flatMap(PositionTracker.init(fen:)) ?? PositionTracker()
        var sync = tracker.observe(read.pieces)

        var turnCorrected = false
        if let direct = read.sideToMove, tracker.position.sideToMove != direct {
            tracker.forceSideToMove(direct)
            turnCorrected = true
            sync = PositionTracker.Sync(
                moves: sync.moves,
                sans: sync.sans,
                fen: tracker.position.fen,
                didResync: true
            )
        }
        store.trackedFEN = tracker.position.fen

        let note: String
        if turnCorrected {
            note = "turn corrected from board highlight"
        } else if sync.didResync {
            note = "resynced to board"
        } else if let last = sync.lastSAN {
            note = sync.moves.count > 1
                ? "detected \(sync.sans.joined(separator: " "))"
                : "detected \(last)"
        } else {
            note = tracker.position.sideToMove == .white ? "White to move" : "Black to move"
        }

        let trackMs = Date().timeIntervalSince(trackStart)
        let position = tracker.position

        let engineStart = Date()
        do {
            let depth = LocalStockfishBackend.shared.currentDepth
            var move = try await cache.value(
                for: position.fen,
                cacheKey: "d\(depth)|\(position.fen)",
                chain: .default
            )
            var resolved: Move?
            if let engineMove = position.move(uci: move.uci) {
                resolved = engineMove
                move.san = SAN.san(for: engineMove, in: position)
                let pv = move.principalVariationSAN(from: position)
                if !pv.isEmpty {
                    move = EngineMove(
                        uci: move.uci,
                        san: move.san,
                        principalVariation: pv,
                        evalText: move.evalText,
                        provenance: move.provenance
                    )
                }
            }
            let explained = resolved ?? sync.lastMove
            let why = explained.map {
                MoveExplainer.explain(move: $0, in: position, evalText: move.evalText)
            } ?? ""

            return Outcome(
                fen: position.fen,
                readFEN: read.fen,
                rectangle: read.rect,
                trusted: true,
                trackingNote: note,
                move: move,
                failure: nil,
                why: why,
                position: position,
                explainedMove: explained,
                playerEval: position.sideToMove == .black
                    ? flippedEvaluation(move.evalText)
                    : move.evalText,
                pieceSymbol: explained.map { piece -> String in
                    if case let .piece(kind, color) = position.board[piece.from] {
                        return MoveExplainer.symbol(for: kind, color: color)
                    }
                    return ""
                } ?? "",
                tip: explained.map {
                    MoveExplainer.islandTip(move: $0, in: position, evalText: move.evalText)
                } ?? "",
                boardProfileName: profileName,
                timings: describe(read: readMs, track: trackMs,
                                  engine: Date().timeIntervalSince(engineStart),
                                  total: Date().timeIntervalSince(readStart))
            )
        } catch {
            return Outcome(
                fen: position.fen,
                readFEN: read.fen,
                rectangle: read.rect,
                trusted: true,
                trackingNote: note,
                move: nil,
                failure: "Stockfish error: \(error)",
                why: "",
                position: position,
                explainedMove: sync.lastMove,
                playerEval: "",
                pieceSymbol: "",
                tip: "",
                boardProfileName: profileName,
                timings: ""
            )
        }
    }

    private static func relearn(
        from image: PixelImage,
        store: CalibrationStore
    ) throws -> (read: BoardRead, name: String) {
        let (book, rect, verification) = try BoardReader.calibrate(image: image)
        let name = BoardProfile.guessName(light: book.lightRGB, dark: book.darkRGB)
        try store.save(book: book, rect: rect, name: name)
        store.resetTracking()
        return (verification, name)
    }

    private static func autoHeal(
        from image: PixelImage,
        store: CalibrationStore
    ) throws -> BoardRead {
        let anchorFEN = store.trackedFEN ?? FEN.start
        guard let placement = FEN.decode(anchorFEN) else { throw BoardError.notCalibrated }
        let (book, rect, verification) = try BoardReader.calibrate(
            image: image, placement: placement, rect: store.loadRect()
        )
        try store.save(book: book, rect: rect)
        return verification
    }

    private static func describe(read: TimeInterval, track: TimeInterval,
                                 engine: TimeInterval, total: TimeInterval) -> String {
        func ms(_ value: TimeInterval) -> Int { Int((value * 1000).rounded()) }
        return "read \(ms(read)) · track \(ms(track)) · sf \(ms(engine)) · total \(ms(total)) ms"
    }

    // MARK: - Calibrate

    static func calibrate(
        imageData: Data,
        store: CalibrationStore = CalibrationStore()
    ) throws -> BoardRead {
        guard let image = PixelImage(data: imageData) else {
            throw BoardError.unreadableImage
        }
        let (book, rect, verification) = try BoardReader.calibrate(image: image)
        let name = BoardProfile.guessName(light: book.lightRGB, dark: book.darkRGB)
        try store.save(book: book, rect: rect, name: name)
        store.resetTracking()
        return verification
    }

    static func calibrateOffMain(imageData: Data) async throws -> BoardRead {
        try await Task.detached(priority: .userInitiated) {
            try calibrate(imageData: imageData)
        }.value
    }

    // MARK: - Publish

    /// Runs local board analysis + on-device Stockfish and pushes the result straight to
    /// the Dynamic Island. No external API calls.
    static func analyzeAndPublish(imageData: Data) async throws -> Outcome {
        async let islandReady: Void = LiveActivityController.ensureRunning()
        let outcome = try await analyze(imageData: imageData)
        await islandReady

        guard outcome.trusted, outcome.move != nil else {
            await LiveActivityController.update(
                nil,
                why: outcome.failure ?? outcome.why,
                trusted: outcome.trusted,
                playerEval: outcome.playerEval
            )
            return outcome
        }

        await LiveActivityController.update(
            outcome.move,
            why: outcome.why,
            trusted: true,
            playerEval: outcome.playerEval,
            pieceSymbol: outcome.pieceSymbol,
            tip: outcome.tip
        )
        return outcome
    }
}
