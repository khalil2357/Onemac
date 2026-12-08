import SwiftUI
import AppKit

// MARK: - VS Code Dark+ Syntax Highlighter & TextKit-1 Editor

@MainActor
public enum VSCodeSyntaxHighlighter {
    public static let baseFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)

    private static let stringRegex = try? NSRegularExpression(
        pattern: #""([^"\\]|\\.)*"|'([^'\\]|\\.)*'|`([^`\\]|\\.)*`"#,
        options: []
    )
    private static let numberRegex = try? NSRegularExpression(
        pattern: #"\b\d+(?:\.\d+)?\b"#,
        options: []
    )
    private static let functionCallRegex = try? NSRegularExpression(
        pattern: #"\b([A-Za-z_][A-Za-z0-9_]*)\s*(?=\()"#,
        options: []
    )
    private static let typeRegex = try? NSRegularExpression(
        pattern: #"\b[A-Z][A-Za-z0-9_]*\b"#,
        options: []
    )
    private static let controlKeywordsRegex = try? NSRegularExpression(
        pattern: #"\b(?:if|else|for|while|switch|case|default|break|continue|return|import|export|from|as|try|catch|finally|throw|throws|await|async|yield|guard|defer|where|in)\b"#,
        options: []
    )
    private static let keywordsRegex = try? NSRegularExpression(
        pattern: #"\b(?:const|let|var|func|function|class|struct|enum|interface|type|protocol|extension|public|private|internal|fileprivate|open|static|final|override|init|self|super|this|new|true|false|null|nil|undefined|void|SELECT|FROM|WHERE|INSERT|UPDATE|DELETE|CREATE|TABLE|INTO|VALUES|JOIN|ON|GROUP|ORDER|BY|LIMIT|echo|use|namespace|extends|implements)\b"#,
        options: []
    )
    private static let envKeyRegex = try? NSRegularExpression(
        pattern: #"^[A-Za-z_][A-Za-z0-9_]*(?=\s*=)"#,
        options: [.anchorsMatchLines]
    )
    private static let jsonKeyRegex = try? NSRegularExpression(
        pattern: #""([^"\\]|\\.)*"(?=\s*:)"#,
        options: []
    )
    private static let lineCommentRegex = try? NSRegularExpression(
        pattern: #"(//|#).*$"#,
        options: [.anchorsMatchLines]
    )
    private static let blockCommentRegex = try? NSRegularExpression(
        pattern: #"/\*[\s\S]*?\*/"#,
        options: []
    )
    private static let htmlTagRegex = try? NSRegularExpression(
        pattern: #"</?[A-Za-z][A-Za-z0-9:-]*"#,
        options: []
    )

    public static func applyHighlighting(to textStorage: NSTextStorage, fileExtension: String, fileName: String) {
        let fullText = textStorage.string
        let fullRange = NSRange(location: 0, length: (fullText as NSString).length)
        guard fullRange.length > 0 else { return }

        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: OneMacVSCodeTheme.nsForeground
        ]

        guard fullRange.length <= 250_000 else {
            textStorage.beginEditing()
            textStorage.setAttributes(baseAttrs, range: fullRange)
            textStorage.endEditing()
            return
        }

        let ext = fileExtension.lowercased()
        let lowerName = fileName.lowercased()
        let isEnvOrShell = lowerName.hasPrefix(".env") || ext == "sh" || ext == "zsh" || ext == "yml" || ext == "yaml"
        let isJSON = ext == "json"
        let isMarkup = ext == "html" || ext == "xml" || ext == "svg" || ext == "tsx" || ext == "jsx"

        textStorage.beginEditing()
        textStorage.setAttributes(baseAttrs, range: fullRange)

        func paint(_ regex: NSRegularExpression?, _ color: NSColor, group: Int = 0) {
            guard let regex else { return }
            regex.enumerateMatches(in: fullText, options: [], range: fullRange) { match, _, _ in
                guard let match, match.numberOfRanges > group else { return }
                let r = match.range(at: group)
                if r.location != NSNotFound && r.length > 0 {
                    textStorage.addAttribute(.foregroundColor, value: color, range: r)
                }
            }
        }

        if isEnvOrShell {
            paint(numberRegex, OneMacVSCodeTheme.nsNumber)
            paint(stringRegex, OneMacVSCodeTheme.nsString)
            paint(envKeyRegex, OneMacVSCodeTheme.nsVariable)
            paint(lineCommentRegex, OneMacVSCodeTheme.nsComment)
        } else if isJSON {
            paint(numberRegex, OneMacVSCodeTheme.nsNumber)
            paint(keywordsRegex, OneMacVSCodeTheme.nsKeyword)
            paint(stringRegex, OneMacVSCodeTheme.nsString)
            paint(jsonKeyRegex, OneMacVSCodeTheme.nsVariable)
        } else {
            paint(typeRegex, OneMacVSCodeTheme.nsType)
            paint(functionCallRegex, OneMacVSCodeTheme.nsFunction, group: 1)
            paint(numberRegex, OneMacVSCodeTheme.nsNumber)
            if isMarkup {
                paint(htmlTagRegex, OneMacVSCodeTheme.nsKeyword)
            }
            paint(keywordsRegex, OneMacVSCodeTheme.nsKeyword)
            paint(controlKeywordsRegex, OneMacVSCodeTheme.nsControl)
            paint(stringRegex, OneMacVSCodeTheme.nsString)
            paint(lineCommentRegex, OneMacVSCodeTheme.nsComment)
            paint(blockCommentRegex, OneMacVSCodeTheme.nsComment)
        }

        textStorage.endEditing()
    }
}

/// Ensures TextKit-1 `NSTextView` keeps valid container width and layout whenever SwiftUI resizes `NSScrollView`.
@MainActor
public final class VSCodeEditorScrollView: NSScrollView {
    public weak var codeTextView: NSTextView?

    public override func layout() {
        super.layout()
        syncTextViewFrame()
    }

    public func syncTextViewFrame() {
        guard let tv = codeTextView, let container = tv.textContainer else { return }
        let targetWidth = max(240, contentView.bounds.width)
        let targetMinHeight = max(200, contentView.bounds.height)
        if abs(container.containerSize.width - targetWidth) > 0.5 {
            container.containerSize = NSSize(width: targetWidth, height: CGFloat.greatestFiniteMagnitude)
        }
        tv.minSize = NSSize(width: targetWidth, height: targetMinHeight)
        if abs(tv.frame.size.width - targetWidth) > 0.5 || tv.frame.size.height < targetMinHeight {
            tv.setFrameSize(NSSize(width: targetWidth, height: max(tv.frame.size.height, targetMinHeight)))
        }
        if let lm = tv.layoutManager {
            lm.ensureLayout(for: container)
        }
    }
}

@MainActor
public enum VSCodeEditorBuilder {
    /// Builds an explicit TextKit-1 scroll + text view + line-number ruler pipeline (avoids macOS TextKit-2/TextKit-1 switch blanks).
    public static func makeConfiguredScrollView(
        initialText: String = "",
        fileURL: URL? = nil,
        frameSize: NSSize = NSSize(width: 800, height: 500)
    ) -> (scroll: VSCodeEditorScrollView, textView: NSTextView, ruler: VSCodeLineNumberRulerView) {
        let initWidth = max(320, frameSize.width)
        let initHeight = max(220, frameSize.height)

        let textStorage = NSTextStorage(string: initialText)
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)

        let textContainer = NSTextContainer(size: NSSize(width: initWidth, height: CGFloat.greatestFiniteMagnitude))
        textContainer.widthTracksTextView = true
        textContainer.heightTracksTextView = false
        layoutManager.addTextContainer(textContainer)

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: initWidth, height: initHeight), textContainer: textContainer)
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.drawsBackground = true
        textView.backgroundColor = OneMacVSCodeTheme.nsEditorBackground
        textView.insertionPointColor = OneMacVSCodeTheme.nsForeground
        textView.selectedTextAttributes = [
            .backgroundColor: OneMacVSCodeTheme.nsSelectionBackground,
            .foregroundColor: OneMacVSCodeTheme.nsForeground
        ]
        textView.typingAttributes = [
            .font: VSCodeSyntaxHighlighter.baseFont,
            .foregroundColor: OneMacVSCodeTheme.nsForeground
        ]
        textView.font = VSCodeSyntaxHighlighter.baseFont
        textView.textColor = OneMacVSCodeTheme.nsForeground
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.minSize = NSSize(width: initWidth, height: initHeight)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]

        VSCodeSyntaxHighlighter.applyHighlighting(
            to: textStorage,
            fileExtension: fileURL?.pathExtension ?? "",
            fileName: fileURL?.lastPathComponent ?? ""
        )

        let scroll = VSCodeEditorScrollView(frame: NSRect(origin: .zero, size: NSSize(width: initWidth, height: initHeight)))
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = true
        scroll.backgroundColor = OneMacVSCodeTheme.nsEditorBackground
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true
        scroll.codeTextView = textView
        scroll.documentView = textView

        let ruler = VSCodeLineNumberRulerView(scrollView: scroll, orientation: .verticalRuler)
        ruler.targetTextView = textView
        scroll.verticalRulerView = ruler

        scroll.layoutSubtreeIfNeeded()
        layoutManager.ensureLayout(for: textContainer)
        return (scroll, textView, ruler)
    }
}

public final class VSCodeLineNumberRulerView: NSRulerView {
    private let lineNumberFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)

    public weak var targetTextView: NSTextView? {
        didSet {
            clientView = targetTextView
        }
    }

    public override var requiredThickness: CGFloat {
        guard let textView = targetTextView else { return 44 }
        let lineCount = max(1, textView.string.components(separatedBy: "\n").count)
        let digits = max(2, String(lineCount).count)
        return CGFloat(digits) * 8.0 + 22.0
    }

    public override func drawHashMarksAndLabels(in rect: NSRect) {
        OneMacVSCodeTheme.nsEditorBackground.setFill()
        rect.fill()

        OneMacVSCodeTheme.nsBorder.setFill()
        NSRect(x: bounds.maxX - 1, y: rect.minY, width: 1, height: rect.height).fill()

        guard let textView = targetTextView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else {
            return
        }

        layoutManager.ensureLayout(for: textContainer)

        let visibleRect = scrollView?.contentView.bounds ?? rect
        let relativePoint = convert(NSPoint.zero, from: textView)
        let nsString = textView.string as NSString
        let glyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: textContainer)
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)

        var lineNumber = 1
        let prefixRange = NSRange(location: 0, length: min(charRange.location, nsString.length))
        nsString.enumerateSubstrings(in: prefixRange, options: [.byLines, .substringNotRequired]) { _, _, _, _ in
            lineNumber += 1
        }

        let selectedLocation = textView.selectedRange().location
        let activeLineStart = nsString.length == 0
            ? 0
            : nsString.lineRange(for: NSRange(location: min(selectedLocation, max(0, nsString.length - 1)), length: 0)).location

        if nsString.length == 0 {
            drawLineLabel(number: 1, y: relativePoint.y + textView.textContainerInset.height, isActive: true)
            return
        }

        var index = charRange.location
        while index <= NSMaxRange(charRange) && index <= nsString.length {
            if index == nsString.length {
                if nsString.hasSuffix("\n") {
                    let extraRect = layoutManager.extraLineFragmentRect
                    let yPos = relativePoint.y + extraRect.minY + textView.textContainerInset.height
                    let isActive = selectedLocation == nsString.length
                    drawLineLabel(number: lineNumber, y: yPos, isActive: isActive)
                }
                break
            }
            let lineRange = nsString.lineRange(for: NSRange(location: index, length: 0))
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: lineRange.location)
            var lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil, withoutAdditionalLayout: true)
            lineRect.origin.y += relativePoint.y + textView.textContainerInset.height

            let isActive = lineRange.location == activeLineStart
            drawLineLabel(number: lineNumber, y: lineRect.minY, isActive: isActive)

            lineNumber += 1
            let nextIndex = NSMaxRange(lineRange)
            if nextIndex <= index { break }
            index = nextIndex
        }
    }

    private func drawLineLabel(number: Int, y: CGFloat, isActive: Bool) {
        let str = "\(number)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: lineNumberFont,
            .foregroundColor: isActive ? OneMacVSCodeTheme.nsLineNumberActive : OneMacVSCodeTheme.nsLineNumber
        ]
        let size = str.size(withAttributes: attrs)
        let drawPoint = NSPoint(x: bounds.width - size.width - 10, y: y + 1)
        str.draw(at: drawPoint, withAttributes: attrs)
    }
}

public struct VSCodeCodeEditorRepresentable: NSViewRepresentable {
    @Binding var text: String
    let fileURL: URL?
    @Binding var cursorLine: Int
    @Binding var cursorColumn: Int

    public init(
        text: Binding<String>,
        fileURL: URL?,
        cursorLine: Binding<Int>,
        cursorColumn: Binding<Int>
    ) {
        self._text = text
        self.fileURL = fileURL
        self._cursorLine = cursorLine
        self._cursorColumn = cursorColumn
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> VSCodeEditorScrollView {
        let built = VSCodeEditorBuilder.makeConfiguredScrollView(initialText: text, fileURL: fileURL)
        built.textView.delegate = context.coordinator
        context.coordinator.applyTextProgrammatically(text, to: built.textView, fileURL: fileURL, ruler: built.ruler, scrollView: built.scroll)
        return built.scroll
    }

    public func updateNSView(_ nsView: VSCodeEditorScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = nsView.codeTextView,
              let ruler = nsView.verticalRulerView as? VSCodeLineNumberRulerView else {
            return
        }
        nsView.syncTextViewFrame()
        let fileChanged = context.coordinator.lastFileURL != fileURL
        if fileChanged || textView.string != text {
            context.coordinator.applyTextProgrammatically(text, to: textView, fileURL: fileURL, ruler: ruler, scrollView: nsView)
        }
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: VSCodeCodeEditorRepresentable
        var lastFileURL: URL?
        private var isUpdatingProgrammatically = false

        init(parent: VSCodeCodeEditorRepresentable) {
            self.parent = parent
        }

        func applyTextProgrammatically(
            _ newText: String,
            to textView: NSTextView,
            fileURL: URL?,
            ruler: VSCodeLineNumberRulerView,
            scrollView: VSCodeEditorScrollView?
        ) {
            isUpdatingProgrammatically = true
            defer { isUpdatingProgrammatically = false }

            let oldSelection = textView.selectedRange()
            textView.string = newText
            lastFileURL = fileURL
            textView.typingAttributes = [
                .font: VSCodeSyntaxHighlighter.baseFont,
                .foregroundColor: OneMacVSCodeTheme.nsForeground
            ]
            if let storage = textView.textStorage {
                VSCodeSyntaxHighlighter.applyHighlighting(
                    to: storage,
                    fileExtension: fileURL?.pathExtension ?? "",
                    fileName: fileURL?.lastPathComponent ?? ""
                )
            }
            let maxLoc = (newText as NSString).length
            let safeLoc = fileURL != lastFileURL ? 0 : min(oldSelection.location, maxLoc)
            textView.setSelectedRange(NSRange(location: safeLoc, length: 0))
            scrollView?.syncTextViewFrame()
            textView.needsDisplay = true
            ruler.needsDisplay = true
        }

        public func textDidChange(_ notification: Notification) {
            guard !isUpdatingProgrammatically, let textView = notification.object as? NSTextView else { return }
            let current = textView.string
            if parent.text != current {
                parent.text = current
            }
            if let storage = textView.textStorage {
                let savedRange = textView.selectedRange()
                VSCodeSyntaxHighlighter.applyHighlighting(
                    to: storage,
                    fileExtension: parent.fileURL?.pathExtension ?? "",
                    fileName: parent.fileURL?.lastPathComponent ?? ""
                )
                let maxLoc = (current as NSString).length
                textView.setSelectedRange(NSRange(location: min(savedRange.location, maxLoc), length: min(savedRange.length, max(0, maxLoc - min(savedRange.location, maxLoc)))))
            }
            updateCursorPosition(textView)
            (textView.enclosingScrollView as? VSCodeEditorScrollView)?.syncTextViewFrame()
            textView.needsDisplay = true
            (textView.enclosingScrollView?.verticalRulerView as? VSCodeLineNumberRulerView)?.needsDisplay = true
        }

        public func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            updateCursorPosition(textView)
            (textView.enclosingScrollView?.verticalRulerView as? VSCodeLineNumberRulerView)?.needsDisplay = true
        }

        private func updateCursorPosition(_ textView: NSTextView) {
            let nsStr = textView.string as NSString
            let loc = min(textView.selectedRange().location, nsStr.length)
            let prefix = nsStr.substring(to: loc)
            let parts = prefix.components(separatedBy: "\n")
            let line = max(1, parts.count)
            let col = max(1, (parts.last?.count ?? 0) + 1)
            if parent.cursorLine != line { parent.cursorLine = line }
            if parent.cursorColumn != col { parent.cursorColumn = col }
        }
    }
}

// MARK: - Clean High-Level Interactive Project Map View (Integrated with VS Code + Editor)

public struct ProjectMapInteractiveView: View {
    @ObservedObject var hub: ProjectHubCoordinator
    let project: ManagedProject
    let onOpenDatabaseTab: () -> Void

    public init(
        hub: ProjectHubCoordinator,
        project: ManagedProject,
        onOpenDatabaseTab: @escaping () -> Void
    ) {
        self.hub = hub
        self.project = project
        self.onOpenDatabaseTab = onOpenDatabaseTab
    }

    public var body: some View {
        let map = hub.projectMap

        Group {
            if let map, map.projectId == project.id {
                ScrollView(showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 14) {
                        workspaceSummaryNode(map)

                        if !map.modules.isEmpty || project.databaseLink != nil {
                            let cols = [GridItem(.adaptive(minimum: 270, maximum: 460), spacing: 12)]
                            LazyVGrid(columns: cols, alignment: .leading, spacing: 12) {
                                ForEach(map.modules) { module in
                                    moduleMapCard(module)
                                }
                                if let dbLink = project.databaseLink {
                                    databaseMapCard(dbLink)
                                }
                            }
                        }

                        if !map.rootDirectories.isEmpty || !map.rootFiles.isEmpty {
                            rootMapSection(map)
                        }
                    }
                    .padding(14)
                }
            } else {
                ProgressView("Mapping \(project.name)…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(OneMacVSCodeTheme.editorBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.75)
        )
        .onAppear {
            if hub.projectMap?.projectId != project.id {
                hub.refreshProjectMap(for: project)
            }
        }
    }

    private func workspaceSummaryNode(_ map: ProjectMapSnapshot) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(map.projectName)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(OneMacVSCodeTheme.foreground)
                    if let branch = map.gitBranch {
                        Text(branch)
                            .font(.caption.monospaced())
                            .foregroundStyle(OneMacVSCodeTheme.syntaxVariable)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(OneMacVSCodeTheme.tabSelectedBackground, in: Capsule())
                    }
                }
                Text("\(map.totalIndexedFiles) indexed files  •  Click any node below to edit or jump to VS Code")
                    .font(.caption)
                    .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
            }

            Spacer()

            Button("Open in VS Code") {
                hub.openInVSCode(project)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.bottom, 4)
    }

    private func moduleMapCard(_ module: ProjectMapModule) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(moduleStatusColor(module.runState))
                    .frame(width: 8, height: 8)
                Text(module.roleLabel)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(OneMacVSCodeTheme.foreground)
                Text(module.frameworkName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(OneMacVSCodeTheme.syntaxType)
                if let port = module.portText {
                    Text(port)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(module.runState == .running ? OneMacVSCodeTheme.runningGreen : OneMacVSCodeTheme.placeholderForeground)
                }
                Spacer()
                Button("Open Folder") {
                    hub.selectedDetailTab = 1
                    hub.filesAndMapMode = .editor
                    hub.openDirectoryInExplorer(module.directoryURL, for: project)
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(OneMacVSCodeTheme.syntaxVariable)
            }

            if !module.subDirectories.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(module.subDirectories.prefix(6)) { dirNode in
                            Button {
                                hub.openMapNodeInEditor(dirNode, for: project)
                            } label: {
                                Text("\(dirNode.title)/")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(OneMacVSCodeTheme.syntaxKeyword)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(OneMacVSCodeTheme.editorBackground, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(module.keyFiles.prefix(6)) { fileNode in
                    cleanMapFileRow(fileNode)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(OneMacVSCodeTheme.sideBarBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.75)
        )
        .contextMenu {
            Button("Open Module in VS Code") {
                hub.openNodeInVSCode(module.directoryURL, in: project)
            }
            Button("Open Terminal Here") {
                let target: ProjectTerminalTarget = module.roleLabel.lowercased() == "backend" ? .backend : (module.roleLabel.lowercased() == "frontend" ? .frontend : .workspace)
                hub.addTerminal(for: project, target: target)
                hub.selectedDetailTab = 2
            }
        }
    }

    private func databaseMapCard(_ dbLink: EnvDatabaseLink) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(OneMacVSCodeTheme.syntaxConstant)
                    .frame(width: 8, height: 8)
                Text("Database")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(OneMacVSCodeTheme.foreground)
                Text(dbLink.engine.displayName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(OneMacVSCodeTheme.syntaxConstant)
                Spacer()
                Button("Manage") {
                    onOpenDatabaseTab()
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(OneMacVSCodeTheme.accent)
            }

            Text(dbLink.databaseName)
                .font(.callout.monospaced().weight(.medium))
                .foregroundStyle(OneMacVSCodeTheme.foreground)

            Text("\(dbLink.username)@\(dbLink.host):\(dbLink.port)")
                .font(.caption2.monospaced())
                .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)

            Button("Open DB Terminal") {
                hub.addTerminal(for: project, target: .database)
                hub.selectedDetailTab = 2
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(OneMacVSCodeTheme.sideBarBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(OneMacVSCodeTheme.border, lineWidth: 0.75)
        )
    }

    private func rootMapSection(_ map: ProjectMapSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Quick Jump — Folders & Key Files")
                .font(.caption.weight(.semibold))
                .foregroundStyle(OneMacVSCodeTheme.mutedForeground)

            if !map.rootDirectories.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(map.rootDirectories.prefix(10)) { dirNode in
                            Button {
                                hub.openMapNodeInEditor(dirNode, for: project)
                            } label: {
                                Text("\(dirNode.title)/")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(OneMacVSCodeTheme.syntaxKeyword)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(OneMacVSCodeTheme.sideBarBackground, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Open Folder in VS Code") {
                                    hub.openNodeInVSCode(dirNode.url, in: project)
                                }
                            }
                        }
                    }
                }
            }

            let fileCols = [GridItem(.adaptive(minimum: 190, maximum: 290), spacing: 8)]
            LazyVGrid(columns: fileCols, alignment: .leading, spacing: 6) {
                ForEach(map.rootFiles.prefix(10)) { fileNode in
                    cleanMapFileRow(fileNode)
                }
            }
        }
    }

    private func cleanMapFileRow(_ fileNode: ProjectMapNode) -> some View {
        let isActive = hub.selectedEditorFileURL.map { ProjectManagerService.resolveCanonicalURL($0) == ProjectManagerService.resolveCanonicalURL(fileNode.url) } ?? false
        return Button {
            hub.openMapNodeInEditor(fileNode, for: project)
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(nodeKindColor(fileNode.kind))
                    .frame(width: 6, height: 6)
                Text(fileNode.title)
                    .font(.caption.monospaced())
                    .foregroundStyle(isActive ? Color.white : OneMacVSCodeTheme.foreground)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                (isActive ? OneMacVSCodeTheme.accent.opacity(0.32) : OneMacVSCodeTheme.editorBackground.opacity(0.65)),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Edit in OneMac") {
                hub.openMapNodeInEditor(fileNode, for: project)
            }
            Button("Open in VS Code") {
                hub.openNodeInVSCode(fileNode.url, in: project)
            }
        }
    }

    private func nodeKindColor(_ kind: ProjectMapNodeKind) -> Color {
        switch kind {
        case .entryPoint: return OneMacVSCodeTheme.syntaxType
        case .config: return OneMacVSCodeTheme.syntaxFunction
        case .env: return OneMacVSCodeTheme.syntaxComment
        case .directory: return OneMacVSCodeTheme.syntaxKeyword
        case .source: return OneMacVSCodeTheme.syntaxVariable
        }
    }

    private func moduleStatusColor(_ state: ProjectRunState) -> Color {
        switch state {
        case .running: return OneMacVSCodeTheme.runningGreen
        case .starting: return .orange
        case .error: return OneMacVSCodeTheme.syntaxError
        case .stopped: return OneMacVSCodeTheme.placeholderForeground
        }
    }
}
