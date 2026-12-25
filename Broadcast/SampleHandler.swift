import CoreImage
import CoreMedia
import Foundation
import os
import ReplayKit
import UIKit
import UserNotifications

/// Ultra-low-latency local board reader running inside a ReplayKit Broadcast Upload Extension.
///
/// Fast path:
/// 1. Checks a zero-copy luma digest directly on the `CVPixelBuffer` Y-plane (< 0.05 ms).
///    Unchanged frames exit immediately with ZERO GPU readback and ZERO allocations.
/// 2. On pixel change, renders ONLY the cached board rect (less than half the screen).
/// 3. Evaluates with local Stockfish 11 (`d8`, `movetime 75 ms` cap, 4 MB hash).
/// 4. Posts the notification banner IMMEDIATELY without blocking on any suspended socket.
final class SampleHandler: RPBroadcastSampleHandler {
    private let log = Logger(subsystem: "ai.snse.app.broadcast", category: "live")
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    private let workQueue = DispatchQueue(label: "ai.snse.broadcast.frames", qos: .userInteractive)
    private let bridgeQueue = DispatchQueue(label: "ai.snse.broadcast.bridge", qos: .utility)
    private let stateLock = NSLock()
    private let bridgeSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        cfg.timeoutIntervalForRequest = 0.25
        cfg.timeoutIntervalForResource = 0.25
        return URLSession(configuration: cfg)
    }()

    private var busy = false
    private var lastSampleAt: CFAbsoluteTime = 0
    private var lastBoardKey: String = ""
    private var pendingBoardKey: String = ""
    private var pendingConfirmCount = 0
    private var lastNotifID: String?
    private var frameCount = 0
    private var lastDiagAt: CFAbsoluteTime = 0
    private var tracker = PositionTracker()
    private var learnedBook: TemplateBook?
    private var learnedRect: BoardRect?
    private var cachedRect: BoardRect?
    private var cachedSourceSize: CGSize = .zero
    private var lastYDigest: UInt64 = 0
    private var hasVerifiedRead = false
    private var consecutiveMisses = 0
    private var lastBridgeFailed = false

    private static let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB)
    private static let isoFormatter = ISO8601DateFormatter()
    private var reusableRGBA: [UInt8] = []
    /// Check up to 20 FPS when locked onto a board (instant feel, 33% less Metal churn).
    private let minLockedInterval: CFAbsoluteTime = 0.05
    /// Throttle full-screen board searches to 4 FPS so non-board screens stay far below the 50 MB jetsam limit.
    private let minSearchInterval: CFAbsoluteTime = 0.25
    /// Slow down slightly during sustained misses while continuing to watch for a board forever.
    private let minBackoffInterval: CFAbsoluteTime = 0.50

    private static let lichessVideo = TemplateBook(
        entries: TemplateBook.lichess.entries,
        maxShapeDistance: max(TemplateBook.lichess.maxShapeDistance, 22),
        maxColorDistance: max(TemplateBook.lichess.maxColorDistance, 0.26),
        squareSize: nil
    )

    private static var logURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("snse-live.log")
    }

    private static var frameURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("last-frame.png")
    }

    private static func scaleToSource(_ rect: BoardRect, image: PixelImage, sourceSize: CGSize) -> BoardRect {
        guard image.width > 0, image.height > 0, Int(sourceSize.width) != image.width else { return rect }
        let sx = sourceSize.width / CGFloat(image.width)
        let sy = sourceSize.height / CGFloat(image.height)
        let x = Int((CGFloat(rect.x) * sx).rounded())
        let y = Int((CGFloat(rect.y) * sy).rounded())
        let w = Int((CGFloat(rect.width) * sx).rounded())
        var h = Int((CGFloat(rect.height) * sy).rounded())
        // Snap near-square rects back to exact square to avoid 1px rounding drift.
        if abs(w - h) <= 4 {
            h = min(w, Int(sourceSize.height) - y)
        }
        return BoardRect(x: x, y: y, width: w, height: h)
    }

    private func writeLog(_ message: String) {
        log.info("\(message, privacy: .public)")
        let ts = Self.isoFormatter.string(from: Date())
        let line = "[\(ts)] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: Self.logURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: Self.logURL)
        }
    }

    private func saveDebugFrame(_ image: PixelImage) {
        let width = image.width, height = image.height
        let bytesPerRow = width * 4
        guard let provider = CGDataProvider(data: Data(image.rgba) as CFData),
              let cg = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: bytesPerRow,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ),
              let png = UIImage(cgImage: cg).pngData()
        else { return }
        try? png.write(to: Self.frameURL)
    }

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        try? "".write(to: Self.logURL, atomically: true, encoding: .utf8)
        lastBoardKey = ""
        pendingBoardKey = ""
        pendingConfirmCount = 0
        lastNotifID = nil
        frameCount = 0
        lastDiagAt = CFAbsoluteTimeGetCurrent()
        learnedBook = nil
        learnedRect = nil
        cachedRect = nil
        cachedSourceSize = .zero
        lastYDigest = 0
        hasVerifiedRead = false
        consecutiveMisses = 0
        lastBridgeFailed = false
        tracker = PositionTracker()
        writeLog("broadcastStarted")
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        BroadcastStockfish.shared.warmUp()
        postBanner(
            title: "Checkmate Live Ready",
            body: "Switch to Lichess, Chess.com, or TakeTakeTake."
        )
    }

    override func broadcastFinished() {
        writeLog("broadcastFinished (frames=\(frameCount))")
        postBanner(title: "Checkmate Live Stopped", body: "Screen broadcast ended.")
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }

        let now = CFAbsoluteTimeGetCurrent()
        stateLock.lock()
        let requiredInterval: CFAbsoluteTime
        if hasVerifiedRead {
            requiredInterval = minLockedInterval
        } else if consecutiveMisses >= 10 {
            requiredInterval = minBackoffInterval
        } else {
            requiredInterval = minSearchInterval
        }
        guard !busy, now - lastSampleAt >= requiredInterval else {
            stateLock.unlock()
            return
        }
        busy = true
        lastSampleAt = now
        frameCount += 1
        let currentFrame = frameCount
        let rectSnapshot = cachedRect
        let srcSizeSnapshot = cachedSourceSize
        let prevDigest = lastYDigest
        let verifiedSnapshot = hasVerifiedRead
        let hasPending = !pendingBoardKey.isEmpty
        stateLock.unlock()

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            finishFrame()
            return
        }

        // Wrap ALL CoreImage/Metal/pixelBuffer work in autoreleasepool so ReplayKit's
        // high-frequency video thread never accumulates surfaces toward the 50 MB jetsam limit.
        let t0 = CFAbsoluteTimeGetCurrent()
        let bufW = CVPixelBufferGetWidth(pixelBuffer)
        let bufH = CVPixelBufferGetHeight(pixelBuffer)
        let curSize = CGSize(width: bufW, height: bufH)

        // ZERO-COPY FAST PATH: sample raw luma plane directly in RAM before any GPU render.
        // Never skip while a board change is pending confirmation, or the second frame
        // can be suppressed on a stationary board and stall move delivery.
        if let rect = rectSnapshot, srcSizeSnapshot == curSize, verifiedSnapshot, !hasPending {
            let digest = Self.pixelBufferLumaDigest(pixelBuffer, rect: rect)
            if digest != 0 && digest == prevDigest {
                finishFrame()
                return
            }
        }

        var renderedOpt: RenderedFrame?
        var renderMs: Double = 0
        var digestSnapshot: UInt64 = 0
        var usedCrop = false

        autoreleasepool {
            var renderRect: BoardRect? = (srcSizeSnapshot == curSize) ? rectSnapshot : nil
            // Zero-copy exact Y-plane board locator (< 0.1 ms, 0 bytes allocated) so full-width
            // mobile boards lock to exact native coordinates on frame 1 without 600px rounding error.
            if renderRect == nil, let exactRect = Self.findFullWidthBoard(in: pixelBuffer) {
                renderRect = exactRect
                stateLock.lock()
                cachedRect = exactRect
                cachedSourceSize = curSize
                stateLock.unlock()
                if currentFrame <= 5 {
                    writeLog("frame \(currentFrame): exact y-plane rect=\(exactRect.description)")
                }
            }
            usedCrop = (renderRect != nil)
            // Use compact width (600px) only for fallback full-screen searches.
            let searchWidth: CGFloat = usedCrop ? 1206 : 600
            renderedOpt = makePixelImage(
                from: pixelBuffer,
                context: ciContext,
                targetWidth: searchWidth,
                cropRect: renderRect
            )
            renderMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
            if let r = rectSnapshot, srcSizeSnapshot == curSize {
                digestSnapshot = Self.pixelBufferLumaDigest(pixelBuffer, rect: r)
            }
        }

        guard let rendered = renderedOpt else {
            finishFrame()
            return
        }

        if currentFrame <= 3 {
            writeLog("frame \(currentFrame): buf=\(bufW)x\(bufH) cropped=\(usedCrop) -> \(rendered.image.width)x\(rendered.image.height) render=\(String(format: "%.1f", renderMs))ms")
        }

        workQueue.async { [weak self] in
            guard let self else { return }
            defer { self.finishFrame() }
            autoreleasepool {
                self.analyze(
                    image: rendered.image,
                    originOffset: rendered.origin,
                    sourceSize: curSize,
                    isCropped: rendered.isCropped,
                    yDigest: digestSnapshot,
                    renderMs: renderMs,
                    frameNumber: currentFrame,
                    startTime: t0
                )
            }
        }
    }

    private func finishFrame() {
        stateLock.lock()
        busy = false
        stateLock.unlock()
    }

    /// Zero-copy FNV-1a hash of a 24×24 grid sampled straight from the NV12/BGRA buffer.
    /// Quantized (`>> 4`) so H.264/NV12 single-bit compression noise does not cause false re-reads.
    private static func pixelBufferLumaDigest(_ buffer: CVPixelBuffer, rect: BoardRect) -> UInt64 {
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return 0 }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        let bufW = CVPixelBufferGetWidth(buffer)
        let bufH = CVPixelBufferGetHeight(buffer)
        let isPlanar = CVPixelBufferIsPlanar(buffer)
        let planeIndex = 0

        guard let base = isPlanar
            ? CVPixelBufferGetBaseAddressOfPlane(buffer, planeIndex)
            : CVPixelBufferGetBaseAddress(buffer)
        else { return 0 }

        let bpr = isPlanar
            ? CVPixelBufferGetBytesPerRowOfPlane(buffer, planeIndex)
            : CVPixelBufferGetBytesPerRow(buffer)
        let bpp = isPlanar ? 1 : 4

        let ptr = base.assumingMemoryBound(to: UInt8.self)
        let minX = max(0, min(bufW - 1, rect.x))
        let minY = max(0, min(bufH - 1, rect.y))
        let maxX = max(minX + 1, min(bufW, rect.x + rect.width))
        let maxY = max(minY + 1, min(bufH, rect.y + rect.height))
        let stepX = max(1, (maxX - minX) / 24)
        let stepY = max(1, (maxY - minY) / 24)

        var hash: UInt64 = 14695981039346656037
        var y = minY + stepY / 2
        while y < maxY {
            let row = y * bpr
            var x = minX + stepX / 2
            while x < maxX {
                let v = ptr[row + x * bpp] >> 4
                hash ^= UInt64(v)
                hash &*= 1099511628211
                x += stepX
            }
            y += stepY
        }
        return hash
    }

    private func analyze(
        image: PixelImage,
        originOffset: (x: Int, y: Int),
        sourceSize: CGSize,
        isCropped: Bool,
        yDigest: UInt64,
        renderMs: Double,
        frameNumber: Int,
        startTime: CFAbsoluteTime
    ) {
        let tRead = CFAbsoluteTimeGetCurrent()

        let located: BoardRect?
        if isCropped {
            located = BoardRect(x: 0, y: 0, width: image.width, height: image.height)
        } else if let c = cachedRect, cachedSourceSize == sourceSize, Int(sourceSize.width) == image.width, BoardReader.fits(c, in: image) {
            located = c
        } else {
            let found = Self.findFullWidthBoard(image) ?? BoardLocator.locateAny(image)
            located = found
            if let found {
                let scaledFound = Self.scaleToSource(found, image: image, sourceSize: sourceSize)
                stateLock.lock()
                cachedRect = scaledFound
                cachedSourceSize = sourceSize
                stateLock.unlock()
                writeLog("frame \(frameNumber): located rect=\(scaledFound.description)")
            }
        }

        var read: BoardRead?
        var autoCalError = ""
        var lichessError = ""

        // 1. Built-in real Lichess book FIRST (instant, zero starting-position needed).
        if let rect = located {
            do {
                let candidate = try BoardReader.read(
                    image: image,
                    book: Self.lichessVideo,
                    rect: rect,
                    trustSuppliedRect: true
                )
                if candidate.worstShapeDistance <= 22 && candidate.minColorMargin >= 0.04 {
                    read = candidate
                    learnedBook = nil
                } else {
                    lichessError = "untrusted worst=\(candidate.worstShapeDistance) margin=\(String(format: "%.2f", candidate.minColorMargin))"
                }
            } catch {
                lichessError = "\(error)"
            }
        }

        // 2. Session-learned book (for non-Lichess apps once auto-calibrated).
        if read == nil, let book = learnedBook, let rect = located {
            let videoBook = TemplateBook(
                entries: book.entries,
                maxShapeDistance: max(book.maxShapeDistance, 22),
                maxColorDistance: max(book.maxColorDistance, 0.26),
                squareSize: book.squareSize,
                lightRGB: book.lightRGB,
                darkRGB: book.darkRGB
            )
            do {
                let candidate = try BoardReader.read(
                    image: image,
                    book: videoBook,
                    rect: rect,
                    trustSuppliedRect: true
                )
                if !candidate.scaleMismatch && candidate.worstShapeDistance <= 22 && candidate.minColorMargin >= 0.04 {
                    read = candidate
                }
            } catch {
                writeLog("frame \(frameNumber): learned err=\(error)")
            }
        }

        // 3. Fallback auto-learn ONLY on native-width frames (never on downscaled 600px search images)
        // so learned templates match the cropped 884px board scale cleanly.
        if read == nil && learnedBook == nil && lastBoardKey.isEmpty && !isCropped && image.width >= Int(sourceSize.width) - 4 {
            do {
                let (book, rect, verification) = try BoardReader.calibrate(image: image, rect: located)
                let scaledRect = Self.scaleToSource(rect, image: image, sourceSize: sourceSize)
                learnedBook = book
                learnedRect = scaledRect
                stateLock.lock()
                cachedRect = scaledRect
                cachedSourceSize = sourceSize
                stateLock.unlock()
                tracker = PositionTracker()
                read = verification
                writeLog("frame \(frameNumber): AUTO-CALIBRATED at \(rect.description) worst=\(verification.worstShapeDistance)")
            } catch {
                autoCalError = "\(error)"
            }
        }

        let readMs = (CFAbsoluteTimeGetCurrent() - tRead) * 1000.0

        guard let verified = read else {
            consecutiveMisses += 1
            // When we have NOT locked a board yet, clear bad rects fast so we find the real board.
            // Once a board IS verified, tolerate temporary overlays (PiP pill / banner / animation).
            let severeMismatch = !hasVerifiedRead && (lichessError.contains("bestDistance") || lichessError.contains("unknownSquare"))
            let missLimit = hasVerifiedRead ? 18 : 3
            if learnedBook != nil && consecutiveMisses >= 10 {
                learnedBook = nil
                learnedRect = nil
                writeLog("frame \(frameNumber): cleared stale learnedBook after \(consecutiveMisses) misses")
            }
            if severeMismatch || consecutiveMisses >= missLimit {
                stateLock.lock()
                cachedRect = nil
                hasVerifiedRead = false
                lastYDigest = 0
                stateLock.unlock()
                consecutiveMisses = 0
            }
            let now = CFAbsoluteTimeGetCurrent()
            if now - lastDiagAt >= 2.0 {
                lastDiagAt = now
                let reason = autoCalError.isEmpty ? lichessError : autoCalError
                if !reason.isEmpty {
                    writeLog("frame \(frameNumber): read miss (\(reason))")
                }
                if lastBoardKey.isEmpty {
                    let hint = located != nil
                        ? "Calibrate: \(reason.prefix(80))"
                        : "No board in \(Int(sourceSize.width))×\(Int(sourceSize.height))"
                    postBanner(title: "Checkmate f\(frameNumber)", body: hint)
                }
            }
            return
        }

        consecutiveMisses = 0
        let boardKey = verified.fen.split(separator: " ").first.map(String.init) ?? verified.fen

        stateLock.lock()
        hasVerifiedRead = true
        if !isCropped, Int(sourceSize.width) == image.width {
            cachedRect = verified.rect
            cachedSourceSize = sourceSize
        }
        stateLock.unlock()

        guard boardKey != lastBoardKey else {
            stateLock.lock()
            pendingBoardKey = ""
            pendingConfirmCount = 0
            if yDigest != 0 { lastYDigest = yDigest }
            stateLock.unlock()
            return
        }
        // Require the exact same board state on 2 consecutive reads (~35 ms apart)
        // so mid-animation piece slides never trigger phantom moves.
        // Do NOT update lastYDigest until confirmed, otherwise the stationary 2nd frame
        // would be skipped by the zero-copy digest fast path.
        if boardKey != pendingBoardKey {
            stateLock.lock()
            pendingBoardKey = boardKey
            pendingConfirmCount = 1
            stateLock.unlock()
            return
        }
        pendingConfirmCount += 1
        guard pendingConfirmCount >= 2 else { return }
        stateLock.lock()
        pendingBoardKey = ""
        pendingConfirmCount = 0
        if yDigest != 0 { lastYDigest = yDigest }
        stateLock.unlock()
        lastBoardKey = boardKey

        _ = tracker.observe(verified.pieces)
        let userColor: PieceColor = verified.orientation.isFlipped ? .black : .white
        if let direct = verified.sideToMove {
            if tracker.position.sideToMove != direct {
                tracker.forceSideToMove(direct)
            }
            // Wait only when we have direct visual evidence it's the opponent's turn.
            if direct != userColor {
                writeLog("frame \(frameNumber): board changed (opponent turn \(direct)) read=\(String(format: "%.1f", readMs))ms")
                return
            }
        } else if tracker.position.sideToMove != userColor {
            // No last-move highlight detected — don't silently drop moves if tracker fell out of sync.
            tracker.forceSideToMove(userColor)
        }

        let position = tracker.position
        let tSF = CFAbsoluteTimeGetCurrent()
        guard let rawMove = BroadcastStockfish.shared.evaluate(fen: position.fen) else {
            writeLog("frame \(frameNumber): stockfish nil for \(position.fen)")
            return
        }
        let sfMs = (CFAbsoluteTimeGetCurrent() - tSF) * 1000.0

        var moveTitle = rawMove.displayMove
        var coords = ""
        var pvLine = ""
        if let resolved = position.move(uci: rawMove.uci) {
            moveTitle = SAN.san(for: resolved, in: position)
            pvLine = rawMove.principalVariationSAN(from: position, plies: 4)
        }
        if rawMove.uci.count >= 4 {
            coords = "\(rawMove.uci.prefix(2)) → \(rawMove.uci.dropFirst(2).prefix(2))"
        }

        let playerEval = position.sideToMove == .black
            ? flippedEvaluation(rawMove.evalText)
            : rawMove.evalText

        let plainOrder: String
        let plainReason: String
        if let resolved = position.move(uci: rawMove.uci) {
            let fromSq = rawMove.uci.prefix(2)
            let toSq = rawMove.uci.dropFirst(2).prefix(2)
            let pieceWord = Self.pieceName(from: position.board[resolved.from])
            if case let .piece(captured, _) = position.board[resolved.to] {
                plainOrder = "Take \(Self.kindName(captured)) on \(toSq)"
                plainReason = "Move your \(pieceWord) from \(fromSq) to \(toSq)."
            } else {
                plainOrder = "Move \(pieceWord) \(fromSq) → \(toSq)"
                plainReason = MoveExplainer.islandTip(move: resolved, in: position, evalText: rawMove.evalText)
            }
        } else {
            plainOrder = "Move \(moveTitle)"
            plainReason = coords
        }

        let title = "\(plainOrder)  (\(playerEval))"
        var pieceSymbol = ""
        if let resolved = position.move(uci: rawMove.uci),
           case let .piece(kind, color) = position.board[resolved.from] {
            pieceSymbol = MoveExplainer.symbol(for: kind, color: color)
        }

        // POST BANNER IMMEDIATELY — ZERO BLOCKING ON LOOPBACK SOCKET.
        postBanner(title: title, body: plainReason)

        let totalMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
        writeLog(
            "frame \(frameNumber): POST \(title) | fen=\(position.fen) | render=\(String(format: "%.1f", renderMs))ms read=\(String(format: "%.1f", readMs))ms sf=\(String(format: "%.1f", sfMs))ms total=\(String(format: "%.1f", totalMs))ms"
        )

        // Fire-and-forget loopback update for when Checkmate happens to be active (or PiP is running).
        bridgeQueue.async { [weak self] in
            self?.pushToDynamicIslandAsync(
                uci: rawMove.uci,
                san: moveTitle,
                evalText: playerEval,
                pv: pvLine,
                plainOrder: plainOrder,
                plainReason: plainReason,
                pieceSymbol: pieceSymbol
            )
        }
    }

    private static func pieceName(from piece: Piece) -> String {
        if case let .piece(kind, _) = piece { return kindName(kind) }
        return "piece"
    }

    private static func kindName(_ kind: PieceKind) -> String {
        switch kind {
        case .pawn: return "pawn"
        case .knight: return "knight"
        case .bishop: return "bishop"
        case .rook: return "rook"
        case .queen: return "queen"
        case .king: return "king"
        }
    }

    private func pushToDynamicIslandAsync(
        uci: String,
        san: String,
        evalText: String,
        pv: String,
        plainOrder: String,
        plainReason: String,
        pieceSymbol: String
    ) {
        struct Payload: Encodable {
            let uci: String
            let san: String
            let evalText: String
            let pv: String
            let plainOrder: String
            let plainReason: String
            let pieceSymbol: String
        }
        let payload = Payload(
            uci: uci,
            san: san,
            evalText: evalText,
            pv: pv,
            plainOrder: plainOrder,
            plainReason: plainReason,
            pieceSymbol: pieceSymbol
        )
        guard let body = try? JSONEncoder().encode(payload),
              let url = URL(string: "http://127.0.0.1:47831/move")
        else { return }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 0.25
        bridgeSession.dataTask(with: request) { [weak self] _, response, error in
            guard let self else { return }
            if let error {
                if !self.lastBridgeFailed {
                    self.lastBridgeFailed = true
                    self.writeLog("bridge ERR=\(error.localizedDescription)")
                }
            } else if let http = response as? HTTPURLResponse {
                self.lastBridgeFailed = false
                self.writeLog("bridge HTTP=\(http.statusCode)")
            }
        }.resume()
    }

    private func postBanner(title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        let prev = lastNotifID
        let newID = "ai.snse.move-\(UUID().uuidString)"
        lastNotifID = newID

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = nil
        if #available(iOS 15.0, *) {
            content.interruptionLevel = .active
            content.relevanceScore = 1.0
        }
        let request = UNNotificationRequest(
            identifier: newID,
            content: content,
            trigger: nil
        )
        center.add(request) { [weak self] error in
            if let error {
                self?.writeLog("notif err=\(error.localizedDescription)")
            } else if let prev {
                // Remove previous banner only AFTER the new one is delivered to prevent race drops.
                center.removeDeliveredNotifications(withIdentifiers: [prev])
            }
        }
    }

    /// Zero-copy exact Y-plane row-band locator (< 0.1 ms, zero RAM allocation) for full-width
    /// mobile chessboards (Lichess / Chess.com). Returns exact native pixel coordinates.
    private static func findFullWidthBoard(in buffer: CVPixelBuffer) -> BoardRect? {
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        let w = CVPixelBufferGetWidth(buffer)
        let h = CVPixelBufferGetHeight(buffer)
        guard w >= 200, h >= w else { return nil }

        let isPlanar = CVPixelBufferIsPlanar(buffer)
        guard let base = isPlanar
            ? CVPixelBufferGetBaseAddressOfPlane(buffer, 0)
            : CVPixelBufferGetBaseAddress(buffer)
        else { return nil }

        let bpr = isPlanar
            ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            : CVPixelBufferGetBytesPerRow(buffer)
        let bpp = isPlanar ? 1 : 4
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        let stepX = max(1, w / 48)
        let needed = (w / stepX) * 45 / 100

        var bestStart = -1
        var bestLen = 0
        var curStart = -1

        for y in 0..<h {
            let row = y * bpr
            var bright = 0
            var x = 0
            while x < w {
                if ptr[row + x * bpp] > 110 { bright += 1 }
                x += stepX
            }
            if bright >= needed {
                if curStart == -1 { curStart = y }
                let len = y - curStart + 1
                if len > bestLen {
                    bestLen = len
                    bestStart = curStart
                }
            } else {
                curStart = -1
            }
        }

        guard bestStart >= 0, abs(bestLen - w) <= max(16, w / 16) else { return nil }
        return BoardRect(x: 0, y: bestStart, width: w, height: min(w, h - bestStart))
    }

    /// Fast 0.3 ms exact Y-band locator for full-width mobile chessboards (Lichess / Chess.com).
    /// Immune to dark-mode chrome, bottom toolbars, and move-highlight tints.
    private static func findFullWidthBoard(_ image: PixelImage) -> BoardRect? {
        let w = image.width, h = image.height
        guard w >= 200, h >= w else { return nil }
        let stepX = max(1, w / 48)
        let needed = (w / stepX) * 45 / 100

        var bestStart = -1
        var bestLen = 0
        var curStart = -1

        for y in 0..<h {
            let row = y * w * 4
            var bright = 0
            var x = 0
            while x < w {
                let o = row + x * 4
                let sum = Int(image.rgba[o]) + Int(image.rgba[o + 1]) + Int(image.rgba[o + 2])
                if sum > 340 { bright += 1 }
                x += stepX
            }
            if bright >= needed {
                if curStart == -1 { curStart = y }
                let len = y - curStart + 1
                if len > bestLen {
                    bestLen = len
                    bestStart = curStart
                }
            } else {
                curStart = -1
            }
        }

        // Accept only a genuinely square-ish band spanning ~full width.
        guard bestStart >= 0, abs(bestLen - w) <= max(16, w / 16) else { return nil }
        return BoardRect(x: 0, y: bestStart, width: w, height: min(w, h - bestStart))
    }

    private struct RenderedFrame {
        let image: PixelImage
        let origin: (x: Int, y: Int)
        let isCropped: Bool
    }

    private func makePixelImage(
        from buffer: CVPixelBuffer,
        context: CIContext,
        targetWidth: CGFloat,
        cropRect: BoardRect?
    ) -> RenderedFrame? {
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard width > 0, height > 0 else { return nil }

        var ciImage = CIImage(cvPixelBuffer: buffer)
        if ciImage.extent.origin != .zero {
            ciImage = ciImage.transformed(
                by: CGAffineTransform(translationX: -ciImage.extent.origin.x, y: -ciImage.extent.origin.y)
            )
        }

        let isCropped: Bool
        let origin: (x: Int, y: Int)
        if let crop = cropRect,
           crop.x >= 0, crop.y >= 0,
           crop.x + crop.width <= width,
           crop.y + crop.height <= height,
           crop.width >= 64, crop.height >= 64 {
            // CoreImage uses bottom-left origin while BoardRect uses top-left origin.
            let ciY = CGFloat(height - (crop.y + crop.height))
            let rect = CGRect(x: CGFloat(crop.x), y: ciY, width: CGFloat(crop.width), height: CGFloat(crop.height))
            ciImage = ciImage.cropped(to: rect)
                .transformed(by: CGAffineTransform(translationX: -rect.origin.x, y: -rect.origin.y))
            isCropped = true
            origin = (crop.x, crop.y)
        } else {
            let scale = min(1.0, targetWidth / CGFloat(width))
            if scale < 1.0 {
                ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            }
            isCropped = false
            origin = (0, 0)
        }

        let outW = max(1, Int(ciImage.extent.width.rounded()))
        let outH = max(1, Int(ciImage.extent.height.rounded()))
        let bytesPerRow = outW * 4
        let neededBytes = bytesPerRow * outH
        guard let colorSpace = Self.srgbSpace else { return nil }

        if reusableRGBA.count != neededBytes {
            reusableRGBA = [UInt8](repeating: 0, count: neededBytes)
        }
        reusableRGBA.withUnsafeMutableBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            context.render(
                ciImage,
                toBitmap: base,
                rowBytes: bytesPerRow,
                bounds: CGRect(x: 0, y: 0, width: outW, height: outH),
                format: .RGBA8,
                colorSpace: colorSpace
            )
        }
        return RenderedFrame(image: PixelImage(width: outW, height: outH, rgba: reusableRGBA), origin: origin, isCropped: isCropped)
    }
}
