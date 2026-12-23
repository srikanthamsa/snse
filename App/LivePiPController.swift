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

    private let frameSize = CGSize(width: 480, height: 150)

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

        // True OLED Obsidian base
        UIColor(red: 0.035, green: 0.035, blue: 0.052, alpha: 1.0).setFill()
        ctx.fill(CGRect(origin: .zero, size: size))

        let accent: UIColor = {
            if evalText.hasPrefix("#") { return UIColor(red: 0.98, green: 0.74, blue: 0.20, alpha: 1) }
            if evalText.hasPrefix("-#") { return UIColor(red: 1.0, green: 0.27, blue: 0.39, alpha: 1) }
            let val = Double(evalText.replacingOccurrences(of: "+", with: "")) ?? 0
            if val >= 0.8 { return UIColor(red: 0.0, green: 0.96, blue: 0.63, alpha: 1) }
            if val <= -0.8 { return UIColor(red: 1.0, green: 0.27, blue: 0.39, alpha: 1) }
            return UIColor(red: 1.0, green: 0.71, blue: 0.80, alpha: 1) // Baby Pink
        }()

        // Soft glowing ambient aura
        if let grad = CGGradient(
            colorsSpace: cs,
            colors: [accent.withAlphaComponent(0.26).cgColor, UIColor.clear.cgColor] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawRadialGradient(
                grad,
                startCenter: CGPoint(x: 90, y: size.height * 0.5),
                startRadius: 4,
                endCenter: CGPoint(x: 90, y: size.height * 0.5),
                endRadius: 210,
                options: []
            )
        }

        // Left status bar accent strip
        let strip = UIBezierPath(roundedRect: CGRect(x: 18, y: 30, width: 6, height: size.height - 60), cornerRadius: 3)
        accent.setFill()
        strip.fill()

        // Main bold move label
        let moveAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: move.count > 6 ? 34 : 52, weight: .black),
            .foregroundColor: UIColor.white,
        ]
        (move as NSString).draw(at: CGPoint(x: 42, y: uci.count >= 4 ? 26 : 44), withAttributes: moveAttrs)

        // Subtle coordinates row underneath
        if uci.count >= 4, uci != "----" {
            let from = String(uci.prefix(2))
            let to = String(uci.dropFirst(2).prefix(2))
            let coordStr = "\(from) → \(to)"
            let coordAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 24, weight: .bold),
                .foregroundColor: UIColor.white.withAlphaComponent(0.68),
            ]
            (coordStr as NSString).draw(at: CGPoint(x: 44, y: 92), withAttributes: coordAttrs)
        }

        // Right-aligned eval pill
        if !evalText.isEmpty {
            let evalAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 28, weight: .black),
                .foregroundColor: accent,
            ]
            let eSize = (evalText as NSString).size(withAttributes: evalAttrs)
            let pillW = eSize.width + 32
            let pillH: CGFloat = 54
            let pillRect = CGRect(x: size.width - pillW - 22, y: (size.height - pillH) / 2, width: pillW, height: pillH)
            let pillPath = UIBezierPath(roundedRect: pillRect, cornerRadius: pillH / 2)
            accent.withAlphaComponent(0.18).setFill()
            pillPath.fill()
            accent.withAlphaComponent(0.55).setStroke()
            pillPath.lineWidth = 2.0
            pillPath.stroke()

            (evalText as NSString).draw(
                at: CGPoint(x: pillRect.midX - eSize.width / 2, y: pillRect.midY - eSize.height / 2),
                withAttributes: evalAttrs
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
