import AVFoundation
import AVKit
import CoreMedia
import CoreVideo
import Foundation
import UIKit

/// Floating Picture-in-Picture (PiP) move pill rendered via `AVSampleBufferDisplayLayer`.
///
/// Works on free personal Apple developer teams with zero App Groups:
/// active PiP legally keeps Checkmate alive in the background so `LiveBridgeServer`
/// (`127.0.0.1:47831`) receives live moves from `SNSEBroadcast` in real time and updates
/// BOTH this floating pill (draggable to any corner over Lichess/Chess.com) AND the
/// Dynamic Island Live Activity simultaneously.
@MainActor
final class LivePiPController: NSObject, ObservableObject,
    AVPictureInPictureControllerDelegate,
    AVPictureInPictureSampleBufferPlaybackDelegate
{
    static let shared = LivePiPController()

    @Published private(set) var isActive = false
    @Published private(set) var isSupported = AVPictureInPictureController.isPictureInPictureSupported()

    private let hostView = UIView(frame: CGRect(x: -4, y: -4, width: 1, height: 1))
    private let displayLayer = AVSampleBufferDisplayLayer()
    private var pipController: AVPictureInPictureController?
    private var keepAliveTimer: Timer?

    private var currentMove = "READY"
    private var currentUCI = ""
    private var currentEval = ""

    /// 2× Retina canvas (480×220, compact 2.18:1 ratio) so iOS PiP stays small
    /// while rendering razor-sharp SF typography and hairline details.
    private let frameSize = CGSize(width: 480, height: 220)

    override private init() {
        super.init()
        displayLayer.frame = CGRect(origin: .zero, size: frameSize)
        displayLayer.videoGravity = .resizeAspect
        hostView.alpha = 0.01
        hostView.isUserInteractionEnabled = false
        hostView.layer.addSublayer(displayLayer)
    }

    func attach(to window: UIWindow?) {
        guard let window, hostView.superview == nil else { return }
        window.addSubview(hostView)
        setupIfNeeded()
    }

    private func setupIfNeeded() {
        guard pipController == nil, AVPictureInPictureController.isPictureInPictureSupported() else { return }
        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        pipController = controller
        enqueueCurrentFrame()
    }

    func toggle() {
        if isActive {
            stop()
        } else {
            start()
        }
    }

    func start() {
        LiveBridgeServer.shared.ensureRunning()
        configureAudioSession()
        if hostView.superview == nil,
           let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows })
            .first(where: { $0.isKeyWindow }) {
            attach(to: window)
        }
        setupIfNeeded()
        enqueueCurrentFrame()
        startKeepAlive()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.pipController?.startPictureInPicture()
        }
    }

    func stop() {
        keepAliveTimer?.invalidate()
        keepAliveTimer = nil
        pipController?.stopPictureInPicture()
        isActive = false
    }

    func update(move: String, uci: String, evalText: String) {
        currentMove = move.isEmpty ? "READY" : move
        currentUCI = uci
        currentEval = evalText
        enqueueCurrentFrame()
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
        try? session.setActive(true)
    }

    /// Re-enqueues a fresh frame every 1.0s so iOS never considers the PiP stream stalled.
    private func startKeepAlive() {
        keepAliveTimer?.invalidate()
        keepAliveTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.enqueueCurrentFrame()
            }
        }
    }

    private func enqueueCurrentFrame() {
        guard let sample = Self.makeSampleBuffer(
            move: currentMove,
            uci: currentUCI,
            evalText: currentEval,
            size: frameSize
        ) else { return }

        if displayLayer.status == .failed {
            displayLayer.flush()
        }
        displayLayer.enqueue(sample)
    }

    // MARK: - AVPictureInPictureControllerDelegate

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        LiveBridgeServer.shared.ensureRunning()
        Task { @MainActor in
            self.isActive = true
            self.enqueueCurrentFrame()
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.isActive = false
            self.keepAliveTimer?.invalidate()
            self.keepAliveTimer = nil
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        Task { @MainActor in
            self.isActive = false
        }
    }

    // MARK: - AVPictureInPictureSampleBufferPlaybackDelegate

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        setPlaying playing: Bool
    ) { }

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> Bool {
        false
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) { }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping () -> Void
    ) {
        completionHandler()
    }

    // MARK: - Pill Frame Renderer (< 0.8 ms per update)

    private static func makeSampleBuffer(
        move: String,
        uci: String,
        evalText: String,
        size: CGSize
    ) -> CMSampleBuffer? {
        let width = Int(size.width)
        let height = Int(size.height)

        var pixelBuffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            // Required by iOS PiP cross-process compositor — without IOSurface backing,
            // AVSampleBufferDisplayLayer displays a solid black window in PiP.
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        ]
        guard CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        ) == kCVReturnSuccess,
              let pb = pixelBuffer
        else { return nil }

        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }

        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let bpr = CVPixelBufferGetBytesPerRow(pb)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: base,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bpr,
            space: cs,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return nil }

        UIGraphicsPushContext(ctx)
        // Flip CoreGraphics to UIKit top-left origin for crisp text drawing
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)

        // Apple-style obsidian surface with subtle vertical depth sheen
        let bgColors = [
            UIColor(red: 0.082, green: 0.082, blue: 0.102, alpha: 1.0).cgColor,
            UIColor(red: 0.043, green: 0.043, blue: 0.055, alpha: 1.0).cgColor,
        ] as CFArray
        if let bgGrad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                bgGrad,
                start: .zero,
                end: CGPoint(x: 0, y: size.height),
                options: []
            )
        }

        // Apple system semantic tint (restrained, zero loud neon bar)
        let statusColor: UIColor = {
            if move == "READY" { return UIColor(white: 0.72, alpha: 1.0) }
            if evalText.hasPrefix("#") { return UIColor(red: 1.0, green: 0.84, blue: 0.04, alpha: 1.0) }   // Apple Gold
            if evalText.hasPrefix("-#") { return UIColor(red: 1.0, green: 0.27, blue: 0.23, alpha: 1.0) } // Apple Red
            let val = Double(evalText.replacingOccurrences(of: "+", with: "")) ?? 0
            if val >= 0.8 { return UIColor(red: 0.19, green: 0.82, blue: 0.35, alpha: 1.0) }             // Apple Green
            if val <= -0.8 { return UIColor(red: 1.0, green: 0.27, blue: 0.23, alpha: 1.0) }             // Apple Red
            return UIColor(red: 0.90, green: 0.90, blue: 0.94, alpha: 1.0)                               // Apple Silver
        }()

        // Ultra-subtle top ambient bloom (barely-there Apple hardware glow)
        if let bloom = CGGradient(
            colorsSpace: cs,
            colors: [statusColor.withAlphaComponent(0.11).cgColor, UIColor.clear.cgColor] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawRadialGradient(
                bloom,
                startCenter: CGPoint(x: size.width * 0.5, y: 0),
                startRadius: 0,
                endCenter: CGPoint(x: size.width * 0.5, y: 0),
                endRadius: 260,
                options: []
            )
        }

        // Crisp 1px top specular highlight
        if let specGrad = CGGradient(
            colorsSpace: cs,
            colors: [
                UIColor.white.withAlphaComponent(0.0).cgColor,
                UIColor.white.withAlphaComponent(0.18).cgColor,
                UIColor.white.withAlphaComponent(0.0).cgColor,
            ] as CFArray,
            locations: [0.0, 0.5, 1.0]
        ) {
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 36, y: 0, width: size.width - 72, height: 1.5))
            ctx.drawLinearGradient(
                specGrad,
                start: CGPoint(x: 36, y: 0),
                end: CGPoint(x: size.width - 36, y: 0),
                options: []
            )
            ctx.restoreGState()
        }

        let isIdle = (uci.count < 4 || uci == "----")
        let sidePad: CGFloat = 34

        // Top row: quiet status dot + micro label (left) & hairline eval pill (right)
        let dotSize: CGFloat = 10
        let dotRect = CGRect(x: sidePad, y: 31, width: dotSize, height: dotSize)
        statusColor.setFill()
        UIBezierPath(ovalIn: dotRect).fill()

        let microText = isIdle ? "CHECKMATE" : (move.isEmpty ? "NEXT MOVE" : move.uppercased())
        let microAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 20, weight: .semibold),
            .foregroundColor: UIColor.white.withAlphaComponent(0.50),
            .kern: 1.8,
        ]
        let microStr = microText as NSString
        microStr.draw(at: CGPoint(x: dotRect.maxX + 12, y: 24), withAttributes: microAttrs)

        if !evalText.isEmpty {
            let evalFont = UIFont.monospacedDigitSystemFont(ofSize: 22, weight: .semibold)
            let evalAttrs: [NSAttributedString.Key: Any] = [
                .font: evalFont,
                .foregroundColor: statusColor,
            ]
            let eSize = (evalText as NSString).size(withAttributes: evalAttrs)
            let pillW = eSize.width + 26
            let pillH: CGFloat = 38
            let pillRect = CGRect(x: size.width - sidePad - pillW, y: 17, width: pillW, height: pillH)
            let pillPath = UIBezierPath(roundedRect: pillRect, cornerRadius: pillH / 2)
            UIColor.white.withAlphaComponent(0.06).setFill()
            pillPath.fill()
            UIColor.white.withAlphaComponent(0.11).setStroke()
            pillPath.lineWidth = 1.0
            pillPath.stroke()
            (evalText as NSString).draw(
                at: CGPoint(x: pillRect.midX - eSize.width / 2, y: pillRect.midY - eSize.height / 2),
                withAttributes: evalAttrs
            )
        }

        // Hero centered move row (pure SF Pro Rounded / Display aesthetic)
        if !isIdle {
            let from = String(uci.prefix(2)).uppercased()
            let to = String(uci.dropFirst(2).prefix(2)).uppercased()

            let sqFont = UIFont.systemFont(ofSize: 78, weight: .bold)
            let arrowFont = UIFont.systemFont(ofSize: 48, weight: .light)

            let attributed = NSMutableAttributedString()
            attributed.append(NSAttributedString(string: from, attributes: [
                .font: sqFont,
                .foregroundColor: UIColor.white.withAlphaComponent(0.72),
                .kern: -1.5,
            ]))
            attributed.append(NSAttributedString(string: "  →  ", attributes: [
                .font: arrowFont,
                .foregroundColor: UIColor.white.withAlphaComponent(0.32),
            ]))
            attributed.append(NSAttributedString(string: to, attributes: [
                .font: sqFont,
                .foregroundColor: UIColor.white,
                .kern: -1.5,
            ]))

            let totalSize = attributed.size()
            let drawOrigin = CGPoint(
                x: (size.width - totalSize.width) / 2,
                y: 84 + (size.height - 84 - totalSize.height) / 2 - 6
            )
            attributed.draw(at: drawOrigin)
        } else {
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 54, weight: .semibold),
                .foregroundColor: UIColor.white.withAlphaComponent(0.88),
                .kern: -1.0,
            ]
            let titleStr = move as NSString
            let tSize = titleStr.size(withAttributes: titleAttrs)
            titleStr.draw(
                at: CGPoint(x: (size.width - tSize.width) / 2, y: 80 + (size.height - 80 - tSize.height) / 2 - 6),
                withAttributes: titleAttrs
            )
        }

        UIGraphicsPopContext()

        var formatDesc: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pb,
            formatDescriptionOut: &formatDesc
        ) == noErr,
              let fmt = formatDesc
        else { return nil }

        let now = CMTimeMakeWithSeconds(CACurrentMediaTime(), preferredTimescale: 600)
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: now, decodeTimeStamp: .invalid)
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pb,
            formatDescription: fmt,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        ) == noErr,
              let sb = sampleBuffer
        else { return nil }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true) {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        return sb
    }
}
