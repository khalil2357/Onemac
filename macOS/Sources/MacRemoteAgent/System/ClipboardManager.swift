import Foundation
import AppKit

public final class ClipboardManager: @unchecked Sendable {
    private let lock = NSLock()
    private var lastChangeCount: Int = NSPasteboard.general.changeCount
    private var timer: DispatchSourceTimer?

    public var onClipboardChanged: (@Sendable (String) -> Void)?

    public init() {}

    public func startMonitoring() {
        lock.lock()
        guard timer == nil else {
            lock.unlock()
            return
        }
        let source = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        source.schedule(deadline: .now() + 0.8, repeating: 0.8)
        source.setEventHandler { [weak self] in
            self?.pollClipboard()
        }
        timer = source
        lock.unlock()
        source.resume()
    }

    public func stopMonitoring() {
        lock.lock()
        let t = timer
        timer = nil
        lock.unlock()
        t?.cancel()
    }

    public func currentText() -> String? {
        NSPasteboard.general.string(forType: .string)
    }

    public func setClipboardText(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        lock.lock()
        lastChangeCount = pb.changeCount
        lock.unlock()
    }

    private func pollClipboard() {
        let pb = NSPasteboard.general
        let current = pb.changeCount
        lock.lock()
        let prev = lastChangeCount
        if current != prev {
            lastChangeCount = current
            lock.unlock()
            if let text = pb.string(forType: .string), !text.isEmpty {
                onClipboardChanged?(text)
            }
        } else {
            lock.unlock()
        }
    }
}
