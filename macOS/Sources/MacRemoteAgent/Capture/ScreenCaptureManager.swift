import Foundation
import ScreenCaptureKit
import CoreImage
import CoreGraphics
import CoreVideo
import AppKit

public final class ScreenCaptureManager: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let captureQueue = DispatchQueue(label: "com.macremote.capture", qos: .userInteractive)
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let lock = NSLock()

    private var stream: SCStream?
    private var isCapturing = false
    private var frameSequence: UInt32 = 0
    private var lastFrameSentAt: CFAbsoluteTime = 0
    private var lastFrame: (width: UInt32, height: UInt32, seq: UInt32, jpegData: Data)?

    // Adaptive streaming parameters
    private var quality: CGFloat = 0.65
    private var maxFps: Int = 30
    private var scale: Double = 0.75
    private var targetWindowId: UInt32?
    private var targetDisplayId: UInt32?

    public var onFrameCaptured: (@Sendable (_ width: UInt32, _ height: UInt32, _ seq: UInt32, _ jpegData: Data) -> Void)?
    public var onStreamError: (@Sendable (Error) -> Void)?

    public static func hasScreenRecordingPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    public static func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public func listShareableWindows() async throws -> [WindowInfo] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        return content.windows.compactMap { win in
            guard win.frame.width >= 100, win.frame.height >= 100 else { return nil }
            let owner = win.owningApplication?.applicationName ?? "System"
            let title = (win.title?.isEmpty == false) ? win.title! : owner
            return WindowInfo(
                windowId: win.windowID,
                title: title,
                ownerName: owner,
                width: Int(win.frame.width),
                height: Int(win.frame.height)
            )
        }
    }

    public func updateConfig(quality: Int?, maxFps: Int?, scale: Double?, windowId: UInt32?, displayId: UInt32?) async throws {
        let (needsRestart, currentlyCapturing) = lock.withLock { () -> (Bool, Bool) in
            var restart = false
            if let quality {
                self.quality = min(max(CGFloat(quality) / 100.0, 0.2), 0.95)
            }
            if let maxFps {
                self.maxFps = min(max(maxFps, 5), 60)
            }
            if let scale {
                let clamped = min(max(scale, 0.25), 1.0)
                if abs(self.scale - clamped) > 0.05 {
                    self.scale = clamped
                    restart = true
                }
            }
            if windowId != self.targetWindowId || displayId != self.targetDisplayId {
                self.targetWindowId = windowId
                self.targetDisplayId = displayId
                restart = true
            }
            return (restart, self.isCapturing)
        }

        if needsRestart && currentlyCapturing {
            try await stopCapture()
            try await startCapture()
        }
    }

    public func latestFrame() -> (width: UInt32, height: UInt32, seq: UInt32, jpegData: Data)? {
        lock.withLock { lastFrame }
    }

    public func startCapture() async throws {
        let params: (winId: UInt32?, dispId: UInt32?, scale: Double, fps: Int, q: CGFloat)? = lock.withLock {
            if isCapturing { return nil }
            return (targetWindowId, targetDisplayId, scale, maxFps, quality)
        }
        guard let params else {
            if let cached = latestFrame() {
                onFrameCaptured?(cached.width, cached.height, cached.seq, cached.jpegData)
            }
            return
        }
        let winId = params.winId
        let dispId = params.dispId
        let currentScale = params.scale
        let currentFps = params.fps

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)

        let filter: SCContentFilter
        var baseWidth = 1920
        var baseHeight = 1080

        if let winId, let window = content.windows.first(where: { $0.windowID == winId }) {
            filter = SCContentFilter(desktopIndependentWindow: window)
            baseWidth = Int(window.frame.width)
            baseHeight = Int(window.frame.height)
        } else {
            let display = content.displays.first(where: { $0.displayID == dispId }) ?? content.displays.first
            guard let display else {
                throw NSError(domain: "MacRemoteCapture", code: -1, userInfo: [NSLocalizedDescriptionKey: "No active display found"])
            }
            filter = SCContentFilter(display: display, excludingWindows: [])
            baseWidth = display.width
            baseHeight = display.height
        }

        let config = SCStreamConfiguration()
        config.width = max(320, Int(Double(baseWidth) * currentScale)) & ~1
        config.height = max(240, Int(Double(baseHeight) * currentScale)) & ~1
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(currentFps))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.scalesToFit = true
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = true
        config.queueDepth = 3

        let newStream = SCStream(filter: filter, configuration: config, delegate: self)
        try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: captureQueue)
        try await newStream.startCapture()

        lock.withLock {
            self.stream = newStream
            self.isCapturing = true
        }

        // Capture an immediate keyframe so idle desktops display right away on Android
        if let cgImage = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
            let ciImage = CIImage(cgImage: cgImage)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            if let jpegData = ciContext.jpegRepresentation(
                of: ciImage,
                colorSpace: colorSpace,
                options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: params.q]
            ) {
                let seq = lock.withLock { () -> UInt32 in
                    frameSequence &+= 1
                    let w = UInt32(cgImage.width)
                    let h = UInt32(cgImage.height)
                    lastFrame = (w, h, frameSequence, jpegData)
                    return frameSequence
                }
                onFrameCaptured?(UInt32(cgImage.width), UInt32(cgImage.height), seq, jpegData)
            }
        }
    }

    public func stopCapture() async throws {
        let activeStream = lock.withLock { () -> SCStream? in
            let s = stream
            stream = nil
            isCapturing = false
            return s
        }

        if let activeStream {
            try? await activeStream.stopCapture()
        }
    }

    // MARK: - SCStreamOutput

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid else { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        lock.lock()
        let fps = maxFps
        let q = quality
        let now = CFAbsoluteTimeGetCurrent()
        let minInterval = 1.0 / Double(fps)
        if now - lastFrameSentAt < minInterval * 0.85 {
            lock.unlock()
            return
        }
        lastFrameSentAt = now
        frameSequence &+= 1
        let seq = frameSequence
        lock.unlock()

        let width = UInt32(CVPixelBufferGetWidth(pixelBuffer))
        let height = UInt32(CVPixelBufferGetHeight(pixelBuffer))
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let jpegData = ciContext.jpegRepresentation(
            of: ciImage,
            colorSpace: colorSpace,
            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: q]
        ) else {
            return
        }

        lock.withLock {
            lastFrame = (width, height, seq, jpegData)
        }
        onFrameCaptured?(width, height, seq, jpegData)
    }

    // MARK: - SCStreamDelegate

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        lock.lock()
        isCapturing = false
        self.stream = nil
        lock.unlock()
        onStreamError?(error)
    }
}
