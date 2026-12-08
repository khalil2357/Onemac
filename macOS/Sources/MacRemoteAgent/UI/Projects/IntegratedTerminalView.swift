import Foundation
import SwiftUI
import AppKit
import Darwin

@MainActor
public final class PTYShellSession: ObservableObject {
    @Published public var isRunning = false
    @Published public var workingDirectory: URL
    public let sessionKey: String
    public var extraEnvironment: [String: String]

    private var masterFD: Int32 = -1
    private var childPid: pid_t = -1
    private var readSource: DispatchSourceRead?
    private let bufferLock = NSLock()
    private var storedText = ""
    public var onOutputUpdate: ((String) -> Void)?

    public init(sessionKey: String, workingDirectory: URL, extraEnvironment: [String: String] = [:]) {
        self.sessionKey = sessionKey
        self.workingDirectory = workingDirectory
        self.extraEnvironment = extraEnvironment
    }

    public func currentBuffer() -> String {
        bufferLock.withLock { storedText }
    }

    public func ensureStarted(baseProjectsRoot: URL) {
        if isRunning && childPid > 0 { return }
        startShell(baseProjectsRoot: baseProjectsRoot)
    }

    public func restartShell(baseProjectsRoot: URL) {
        stopShell()
        clearBuffer()
        startShell(baseProjectsRoot: baseProjectsRoot)
    }

    public func clearBuffer() {
        bufferLock.withLock { storedText = "" }
        onOutputUpdate?("")
    }

    public func startShell(baseProjectsRoot: URL) {
        stopShell()

        guard let validDir = try? ProjectManagerService.validatePathInsideProjects(workingDirectory, baseRoot: baseProjectsRoot) else {
            appendRaw("[Blocked: terminal working directory outside ~/Projects]\n")
            return
        }

        var master: Int32 = -1
        var slave: Int32 = -1
        var winSize = winsize(ws_row: 32, ws_col: 110, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&master, &slave, nil, nil, &winSize) == 0, master >= 0, slave >= 0 else {
            appendRaw("[Failed to allocate PTY for integrated terminal]\n")
            return
        }

        let slaveHandle = FileHandle(fileDescriptor: slave, closeOnDealloc: true)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-i"]
        proc.currentDirectoryURL = validDir
        var mergedExtra: [String: String] = [
            "TERM": "xterm-256color",
            "LANG": "en_US.UTF-8",
            "PROMPT": "%~ %# "
        ]
        for (k, v) in extraEnvironment {
            mergedExtra[k] = v
        }
        var env = RuntimeEnvironmentService.enrichedEnvironment(extra: mergedExtra)
        env.removeValue(forKey: "NO_COLOR")
        proc.environment = env
        proc.standardInput = slaveHandle
        proc.standardOutput = slaveHandle
        proc.standardError = slaveHandle

        do {
            try proc.run()
            self.masterFD = master
            self.childPid = proc.processIdentifier
            self.isRunning = true

            // Close parent's copy of slave fd; child inherits it
            try? slaveHandle.close()

            let flags = fcntl(master, F_GETFL)
            _ = fcntl(master, F_SETFL, flags | O_NONBLOCK)

            let source = Self.makePTYReadSource(
                masterFD: master,
                onOutput: { [weak self] cleaned in
                    Task { @MainActor [weak self] in
                        self?.appendRaw(cleaned)
                    }
                },
                onEOF: { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.handleShellExit()
                    }
                }
            )
            self.readSource = source
            source.resume()

            proc.terminationHandler = Self.makeTerminationHandler { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handleShellExit()
                }
            }
        } catch {
            Darwin.close(master)
            try? slaveHandle.close()
            appendRaw("[Shell failed to start: \(error.localizedDescription)]\n")
        }
    }

    private func handleShellExit() {
        readSource?.cancel()
        readSource = nil
        masterFD = -1
        childPid = -1
        if isRunning {
            isRunning = false
            appendRaw("\n[Shell session ended — click Restart Shell to open a new session]\n")
        }
    }

    public func stopShell() {
        let pidToStop = childPid
        isRunning = false
        readSource?.cancel()
        readSource = nil
        masterFD = -1
        childPid = -1
        if pidToStop > 1 && pidToStop != getpid() {
            ProjectManagerService.terminateManagedProcessTree(rootPid: pidToStop)
        }
    }

    public func sendInput(_ string: String) {
        guard masterFD >= 0, let data = string.data(using: .utf8) else { return }
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            _ = Darwin.write(masterFD, base, data.count)
        }
    }

    public func updateWindowSize(columns: UInt16, rows: UInt16) {
        guard masterFD >= 0 else { return }
        var ws = winsize(ws_row: max(10, rows), ws_col: max(30, columns), ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(masterFD, TIOCSWINSZ, &ws)
    }

    private func appendRaw(_ chunk: String) {
        guard !chunk.isEmpty else { return }
        let updated: String = bufferLock.withLock {
            var next = storedText
            for ch in chunk {
                if ch == "\u{08}" {
                    if !next.isEmpty && next.last != "\n" {
                        next.removeLast()
                    }
                } else {
                    next.append(ch)
                }
            }
            if next.count > 85_000 {
                next = String(next.suffix(65_000))
            }
            storedText = next
            return next
        }
        onOutputUpdate?(updated)
    }

    private nonisolated static func makePTYReadSource(
        masterFD: Int32,
        onOutput: @escaping @Sendable (String) -> Void,
        onEOF: @escaping @Sendable () -> Void
    ) -> DispatchSourceRead {
        let source = DispatchSource.makeReadSource(fileDescriptor: masterFD, queue: DispatchQueue.global(qos: .userInitiated))
        source.setEventHandler {
            var buf = [UInt8](repeating: 0, count: 8192)
            let n = Darwin.read(masterFD, &buf, buf.count)
            if n > 0 {
                let data = Data(buf[0..<n])
                if let raw = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) {
                    onOutput(sanitizeTerminalOutput(raw))
                }
            } else if n == 0 {
                onEOF()
            }
        }
        source.setCancelHandler {
            if masterFD >= 0 {
                Darwin.close(masterFD)
            }
        }
        return source
    }

    private nonisolated static func makeTerminationHandler(onExit: @escaping @Sendable () -> Void) -> @Sendable (Process) -> Void {
        return { _ in onExit() }
    }

    private nonisolated static func sanitizeTerminalOutput(_ input: String) -> String {
        var s = input.replacingOccurrences(of: "\r\n", with: "\n")
        // Strip OSC sequences (e.g. window titles \e]...\a or \e]...\e\\)
        if let oscRegex = try? NSRegularExpression(pattern: "\\x1B\\][^\\x07\\x1B]*(?:\\x07|\\x1B\\\\)", options: []) {
            s = oscRegex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }
        // Strip CSI / ANSI escape sequences (\e[...letter or \e[?2004h/l)
        if let csiRegex = try? NSRegularExpression(pattern: "\\x1B\\[[0-9;?]*[ -/]*[@-~]", options: []) {
            s = csiRegex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }
        // Strip remaining single-char ESC codes and standalone BEL
        if let miscEsc = try? NSRegularExpression(pattern: "\\x1B[@-Z\\\\-_]|\\x07", options: []) {
            s = miscEsc.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }
        // Remove standalone trailing CR from prompt line rewrites without dropping real text
        s = s.replacingOccurrences(of: "\r", with: "")
        return s
    }
}

@MainActor
public final class TerminalSessionPool: ObservableObject {
    private var sessions: [String: PTYShellSession] = [:]

    public init() {}

    public func session(
        forKey key: String,
        directory: URL,
        baseProjectsRoot: URL,
        extraEnvironment: [String: String] = [:],
        autoStart: Bool = true
    ) -> PTYShellSession {
        if let existing = sessions[key] {
            if existing.workingDirectory != directory {
                existing.workingDirectory = directory
                existing.extraEnvironment = extraEnvironment
                if autoStart {
                    existing.restartShell(baseProjectsRoot: baseProjectsRoot)
                }
            } else if autoStart {
                existing.ensureStarted(baseProjectsRoot: baseProjectsRoot)
            }
            return existing
        }
        let created = PTYShellSession(sessionKey: key, workingDirectory: directory, extraEnvironment: extraEnvironment)
        sessions[key] = created
        if autoStart {
            created.ensureStarted(baseProjectsRoot: baseProjectsRoot)
        }
        return created
    }

    public func removeSession(forKey key: String) {
        if let existing = sessions.removeValue(forKey: key) {
            existing.stopShell()
        }
    }

    public func stopAll() {
        for (_, sess) in sessions {
            sess.stopShell()
        }
        sessions.removeAll()
    }
}

public struct IntegratedTerminalView: View {
    @ObservedObject var session: PTYShellSession
    let baseProjectsRoot: URL
    let headerTitle: String?
    let badgeColor: Color
    let onClose: (() -> Void)?

    public init(
        session: PTYShellSession,
        baseProjectsRoot: URL,
        headerTitle: String? = nil,
        badgeColor: Color = OneMacVSCodeTheme.runningGreen,
        onClose: (() -> Void)? = nil
    ) {
        self.session = session
        self.baseProjectsRoot = baseProjectsRoot
        self.headerTitle = headerTitle
        self.badgeColor = badgeColor
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Circle()
                    .fill(session.isRunning ? badgeColor : .orange)
                    .frame(width: 7, height: 7)
                Text(headerTitle ?? "Zsh")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(OneMacVSCodeTheme.foreground)
                Text(session.workingDirectory.lastPathComponent)
                    .font(.caption2.monospaced())
                    .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                    .lineLimit(1)
                Spacer()
                Button("Ctrl+C") {
                    session.sendInput("\u{03}")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button("Clear") {
                    session.clearBuffer()
                    session.sendInput("\u{0C}")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button("Restart") {
                    session.restartShell(baseProjectsRoot: baseProjectsRoot)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                if let onClose {
                    Button {
                        onClose()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.bold))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(OneMacVSCodeTheme.mutedForeground)
                    .help("Close Terminal")
                }
            }

            PTYTerminalRepresentable(session: session)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.75)
                )
        }
    }
}

private struct PTYTerminalRepresentable: NSViewRepresentable {
    @ObservedObject var session: PTYShellSession

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 280))
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = true
        scroll.backgroundColor = OneMacVSCodeTheme.nsEditorBackground

        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.heightTracksTextView = false
        layoutManager.addTextContainer(container)

        let textView = InteractivePTYTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 280), textContainer: container)
        textView.session = session
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = false
        textView.usesFindBar = true
        textView.drawsBackground = true
        textView.backgroundColor = OneMacVSCodeTheme.nsEditorBackground
        textView.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        textView.textColor = OneMacVSCodeTheme.nsForeground
        textView.textContainerInset = NSSize(width: 10, height: 8)
        textView.minSize = NSSize(width: 240, height: 180)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.string = session.currentBuffer()

        scroll.documentView = textView
        context.coordinator.bind(textView: textView, session: session)
        DispatchQueue.main.async {
            textView.window?.makeFirstResponder(textView)
            textView.scrollToEndOfDocument(nil)
        }
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? InteractivePTYTextView else { return }
        let targetW = max(220, nsView.contentView.bounds.width)
        let targetH = max(140, nsView.contentView.bounds.height)
        textView.textContainer?.containerSize = NSSize(width: targetW, height: CGFloat.greatestFiniteMagnitude)
        textView.minSize = NSSize(width: targetW, height: targetH)
        if abs(textView.frame.width - targetW) > 1 {
            textView.setFrameSize(NSSize(width: targetW, height: max(targetH, textView.frame.height)))
        }
        if textView.session !== session {
            textView.session = session
            context.coordinator.bind(textView: textView, session: session)
            textView.string = session.currentBuffer()
            textView.scrollToEndOfDocument(nil)
        }
        let approxCols = UInt16(max(36, Int(targetW / 7.5)))
        let approxRows = UInt16(max(10, Int(targetH / 16.5)))
        session.updateWindowSize(columns: approxCols, rows: approxRows)
    }

    @MainActor
    final class Coordinator {
        private weak var textView: InteractivePTYTextView?
        private var currentSessionKey: String

        init(session: PTYShellSession) {
            self.currentSessionKey = session.sessionKey
        }

        func bind(textView: InteractivePTYTextView, session: PTYShellSession) {
            self.textView = textView
            self.currentSessionKey = session.sessionKey
            session.onOutputUpdate = { [weak textView, weak session] newText in
                guard let textView, let session, textView.session === session else { return }
                textView.string = newText
                textView.scrollToEndOfDocument(nil)
            }
        }
    }
}

private final class InteractivePTYTextView: NSTextView {
    weak var session: PTYShellSession?

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if flags.contains(.command) {
            super.keyDown(with: event)
            return
        }

        if flags.contains(.control), let chars = event.charactersIgnoringModifiers?.lowercased(), let scalar = chars.unicodeScalars.first {
            let val = scalar.value
            if val >= 97 && val <= 122 {
                let ctrlByte = String(UnicodeScalar(val - 96)!)
                session?.sendInput(ctrlByte)
                return
            }
        }

        switch event.keyCode {
        case 36, 76: // Return / Enter
            session?.sendInput("\r")
        case 51: // Delete / Backspace
            session?.sendInput("\u{7F}")
        case 48: // Tab
            session?.sendInput("\t")
        case 53: // Escape
            session?.sendInput("\u{1B}")
        case 126: // Up arrow
            session?.sendInput("\u{1B}[A")
        case 125: // Down arrow
            session?.sendInput("\u{1B}[B")
        case 124: // Right arrow
            session?.sendInput("\u{1B}[C")
        case 123: // Left arrow
            session?.sendInput("\u{1B}[D")
        default:
            if let chars = event.characters, !chars.isEmpty {
                session?.sendInput(chars)
            }
        }
    }

    override func paste(_ sender: Any?) {
        if let str = NSPasteboard.general.string(forType: .string), !str.isEmpty {
            session?.sendInput(str)
        }
    }
}
