import AppKit
import SwiftUI

struct CodeTextViewer: NSViewRepresentable {
    var text: String
    var languageHint: String?
    var highlightedLine: Int?
    var highlightLogLevels: Bool = false
    var autoScrollToEnd: Bool = false
    var searchHighlightQuery: String = ""

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets()
        scrollView.scrollerInsets = NSEdgeInsets()
        scrollView.clipsToBounds = true

        let contentSize = scrollView.contentSize
        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)

        let textContainer = NSTextContainer(
            containerSize: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        )
        textContainer.widthTracksTextView = false
        layoutManager.addTextContainer(textContainer)

        let textView = NSTextView(frame: NSRect(origin: .zero, size: contentSize), textContainer: textContainer)
        textView.minSize = NSSize(width: 0, height: contentSize.height)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.autoresizingMask = [.width]
        textView.isEditable = false
        textView.isSelectable = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.textContainerInset = NSSize(width: 8, height: 10)
        textView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

        scrollView.documentView = textView

        let ruler = LineNumberRulerView(textView: textView)
        ruler.clipsToBounds = true
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true

        context.coordinator.scrollView = scrollView
        context.coordinator.textView = textView
        context.coordinator.rulerView = ruler

        scrollView.backgroundColor = Palette.shared.background
        textView.backgroundColor = Palette.shared.background
        context.coordinator.refreshAppearance(context.environment.colorScheme)
        applyContent(to: context.coordinator)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.refreshAppearance(context.environment.colorScheme)
        if coordinator.lastText != text
            || coordinator.lastLanguageHint != languageHint
            || coordinator.lastHighlightLogLevels != highlightLogLevels
            || coordinator.lastHighlightedLine != highlightedLine
            || coordinator.lastSearchHighlightQuery != searchHighlightQuery {
            applyContent(to: coordinator)
        }
    }

    private func applyContent(to coordinator: Coordinator) {
        guard let textView = coordinator.textView,
              let scrollView = coordinator.scrollView else { return }

        let palette = Palette.shared
        let textChanged = coordinator.lastText != text
        let configChanged = coordinator.lastLanguageHint != languageHint
            || coordinator.lastHighlightLogLevels != highlightLogLevels
            || coordinator.lastSearchHighlightQuery != searchHighlightQuery
        let lineChanged = coordinator.lastHighlightedLine != highlightedLine

        let savedOrigin = scrollView.contentView.bounds.origin

        let canIncrementalAppend = highlightLogLevels
            && textChanged
            && !configChanged
            && !lineChanged
            && !coordinator.lastText.isEmpty
            && text.hasPrefix(coordinator.lastText)
            && searchHighlightQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if canIncrementalAppend, let storage = textView.textStorage {
            let utf8Offset = coordinator.lastText.utf8.count
            if text.utf8.count > utf8Offset {
                if let utf8Idx = text.utf8.index(text.utf8.startIndex, offsetBy: utf8Offset, limitedBy: text.utf8.endIndex),
                   let suffixStart = utf8Idx.samePosition(in: text) {
                    let suffix = String(text[suffixStart...])
                    if coordinator.lastText.hasSuffix("\n") || suffix.hasPrefix("\n") {
                        let suffixAttr = Self.highlight(
                            text: suffix,
                            languageHint: languageHint,
                            highlightLogLevels: true,
                            highlightedLine: nil,
                            searchQuery: "",
                            palette: palette
                        )
                        storage.beginEditing()
                        storage.append(suffixAttr)
                        storage.endEditing()
                    } else {
                        let lastNS = coordinator.lastText as NSString
                        let lastNewlineRange = lastNS.range(of: "\n", options: .backwards)
                        let tailStart = (lastNewlineRange.location != NSNotFound) ? NSMaxRange(lastNewlineRange) : 0
                        let fullNS = text as NSString
                        let tailString = fullNS.substring(from: tailStart)
                        let tailAttr = Self.highlight(
                            text: tailString,
                            languageHint: languageHint,
                            highlightLogLevels: true,
                            highlightedLine: nil,
                            searchQuery: "",
                            palette: palette
                        )
                        let replaceRange = NSRange(location: tailStart, length: max(0, storage.length - tailStart))
                        storage.beginEditing()
                        storage.replaceCharacters(in: replaceRange, with: tailAttr)
                        storage.endEditing()
                    }
                } else {
                    let attributed = Self.highlight(
                        text: text,
                        languageHint: languageHint,
                        highlightLogLevels: highlightLogLevels,
                        highlightedLine: highlightedLine,
                        searchQuery: searchHighlightQuery,
                        palette: palette
                    )
                    storage.setAttributedString(attributed)
                }
            }
        } else if textChanged || configChanged {
            let attributed = Self.highlight(
                text: text,
                languageHint: languageHint,
                highlightLogLevels: highlightLogLevels,
                highlightedLine: highlightedLine,
                searchQuery: searchHighlightQuery,
                palette: palette
            )
            textView.textStorage?.setAttributedString(attributed)
        } else if lineChanged {
            Self.applyLineHighlightOnly(
                to: textView.textStorage,
                text: text,
                highlightedLine: highlightedLine,
                highlightLogLevels: highlightLogLevels,
                searchQuery: searchHighlightQuery,
                palette: palette
            )
        }

        coordinator.lastText = text
        coordinator.lastLanguageHint = languageHint
        coordinator.lastHighlightLogLevels = highlightLogLevels
        coordinator.lastHighlightedLine = highlightedLine
        coordinator.lastSearchHighlightQuery = searchHighlightQuery

        coordinator.rulerView?.highlightedLine = highlightedLine
        coordinator.rulerView?.needsDisplay = true

        let lineStart = highlightedLine.flatMap { line in
            line > 0 ? Self.rangeOfLine(line, in: text)?.location : nil
        }
        let followLog = autoScrollToEnd && (textChanged || configChanged) && !text.isEmpty
        coordinator.positionAfterLayout(lineStart: lineStart, followEnd: followLog,
                                        fallbackOrigin: textChanged ? .zero : savedOrigin)
    }

    @MainActor
    final class Coordinator {
        weak var scrollView: NSScrollView?
        weak var textView: NSTextView?
        weak var rulerView: LineNumberRulerView?
        var lastText: String = ""
        var lastLanguageHint: String?
        var lastHighlightedLine: Int?
        var lastHighlightLogLevels: Bool = false
        var lastSearchHighlightQuery: String = ""
        private var lastColorScheme: ColorScheme?
        private var layoutRevision: UInt = 0

        // Colors in the attributed text resolve during drawing. Switching appearance
        // must not reparse an entire log, reset the selection, or scroll to its end.
        func refreshAppearance(_ scheme: ColorScheme) {
            guard lastColorScheme != scheme else { return }
            lastColorScheme = scheme
            rulerView?.isDark = scheme == .dark
            rulerView?.needsDisplay = true
            textView?.needsDisplay = true
            scrollView?.needsDisplay = true
        }

        // AppKit installs the ruler after makeNSView. Scrolling before that tile
        // shifts the first characters underneath the 46pt line number gutter.
        func positionAfterLayout(lineStart: Int?, followEnd: Bool, fallbackOrigin: NSPoint) {
            layoutRevision &+= 1
            let revision = layoutRevision
            DispatchQueue.main.async { [weak self] in
                guard let self, revision == self.layoutRevision,
                      let scroll = self.scrollView, let text = self.textView else { return }
                scroll.layoutSubtreeIfNeeded()
                let clip = scroll.contentView
                var origin = fallbackOrigin
                if let lineStart, lineStart <= text.string.utf16.count {
                    text.scrollRangeToVisible(NSRange(location: lineStart, length: 0))
                    origin = NSPoint(x: 0, y: clip.bounds.minY)
                } else if followEnd, let container = text.textContainer {
                    text.layoutManager?.ensureLayout(for: container)
                    origin = NSPoint(x: 0, y: max(0, text.bounds.height - clip.bounds.height))
                }
                // With overlay rulers the legal left edge is negative. A zero
                // origin scrolls the content right past the leading gutter.
                if origin.x == 0, let ruler = scroll.verticalRulerView {
                    origin.x = -max(0, ruler.frame.maxX - clip.frame.minX)
                }
                clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin)
                scroll.reflectScrolledClipView(clip)
            }
        }
    }

    // MARK: - Adaptive text colors

    private struct Palette {
        static let shared = Palette()
        let background = WorkbenchTheme.adaptiveColor(0xFAFBFD, 0x080A0F)
        let defaultText = WorkbenchTheme.adaptiveColor(0x1A212E, 0xE2E9F5)
        let timestampText = WorkbenchTheme.adaptiveColor(0x000000, 0xFFFFFF, dayAlpha: 0.40, nightAlpha: 0.38)
        let stageText = WorkbenchTheme.adaptiveColor(0x2563EB, 0x60A5FA)
        let stageBackground = WorkbenchTheme.adaptiveColor(0x2563EB, 0x60A5FA, dayAlpha: 0.07, nightAlpha: 0.11)
        let successText = WorkbenchTheme.adaptiveColor(0x059669, 0x34D399)
        let warningText = WorkbenchTheme.adaptiveColor(0xC76B04, 0xFBBF24)
        let warningBackground = WorkbenchTheme.adaptiveColor(0xC76B04, 0xFBBF24, dayAlpha: 0.09, nightAlpha: 0.11)
        let errorText = WorkbenchTheme.adaptiveColor(0xD12121, 0xF87171)
        let errorBackground = WorkbenchTheme.adaptiveColor(0xD12121, 0xF87171, dayAlpha: 0.10, nightAlpha: 0.14)
        let searchMatchBackground = WorkbenchTheme.adaptiveColor(
            light: .systemYellow.withAlphaComponent(0.44), dark: .systemYellow.withAlphaComponent(0.34))
        let selectedLineBackground = WorkbenchTheme.adaptiveColor(
            light: .controlAccentColor.withAlphaComponent(0.14), dark: .controlAccentColor.withAlphaComponent(0.20))
        let keyword = WorkbenchTheme.adaptiveColor(0xBE185D, 0xF472B6)
        let attribute = WorkbenchTheme.adaptiveColor(0x6D28D9, 0xC084FC)
        let number = WorkbenchTheme.adaptiveColor(0x0369A1, 0x38BDF8)
        let stringLiteral = WorkbenchTheme.adaptiveColor(0xC2410C, 0xFB923C)
        let comment = WorkbenchTheme.adaptiveColor(0x64748B, 0x94A3B8)
    }

    // MARK: - Highlighting & Line Lookup

    private static func rangeOfLine(_ targetLine: Int, in text: String) -> NSRange? {
        guard targetLine >= 1 else { return nil }
        let nsText = text as NSString
        var currentLine = 1
        var index = 0
        let length = nsText.length
        while index <= length {
            let lineRange = nsText.lineRange(for: NSRange(location: min(index, max(0, length - 1)), length: 0))
            if currentLine == targetLine {
                return lineRange
            }
            let nextIndex = NSMaxRange(lineRange)
            if nextIndex <= index || nextIndex >= length {
                break
            }
            index = nextIndex
            currentLine += 1
        }
        return nil
    }

    private static func applyLineHighlightOnly(
        to storage: NSTextStorage?,
        text: String,
        highlightedLine: Int?,
        highlightLogLevels: Bool,
        searchQuery: String,
        palette: Palette
    ) {
        guard let storage else { return }
        let fullRange = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.removeAttribute(.backgroundColor, range: fullRange)
        if highlightLogLevels {
            applyLogLineBackgrounds(to: storage, text: text, palette: palette)
        }
        applySearchHighlights(to: storage, text: text, query: searchQuery, palette: palette)
        if let highlightedLine, let lineRange = rangeOfLine(highlightedLine, in: text),
           NSMaxRange(lineRange) <= storage.length {
            storage.addAttribute(.backgroundColor, value: palette.selectedLineBackground, range: lineRange)
        }
        storage.endEditing()
    }

    private static func highlight(
        text: String,
        languageHint: String?,
        highlightLogLevels: Bool,
        highlightedLine: Int?,
        searchQuery: String,
        palette: Palette
    ) -> NSAttributedString {
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let boldFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)
        let attr = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: palette.defaultText
            ]
        )
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)

        if highlightLogLevels {
            applyLogLineStyling(to: attr, text: text, font: font, boldFont: boldFont, palette: palette)
        } else if nsText.length > 0 && nsText.length <= 450_000 {
            applyCodeSyntaxHighlighting(
                to: attr,
                nsText: nsText,
                fullRange: fullRange,
                languageHint: languageHint,
                boldFont: boldFont,
                palette: palette
            )
        }

        applySearchHighlights(to: attr, text: text, query: searchQuery, palette: palette)

        if let highlightedLine, let lineRange = rangeOfLine(highlightedLine, in: text),
           NSMaxRange(lineRange) <= attr.length {
            attr.addAttribute(.backgroundColor, value: palette.selectedLineBackground, range: lineRange)
        }

        return attr
    }

    private static let timestampRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"^\[\d{2}:\d{2}:\d{2}(?:\.\d+)?\]"#
    )

    private enum LogLineKind {
        case error
        case warning
        case success
        case stage
        case normal
    }

    private static func classifyLogLine(_ line: String) -> LogLineKind {
        let lower = line.lowercased()
        if lower.contains("[error]")
            || lower.contains("error:")
            || lower.contains("fatal error:")
            || lower.contains("** build failed **")
            || lower.contains("** archive failed **")
            || lower.contains("** export failed **") {
            return .error
        }
        if lower.contains("[warning]") || lower.contains("warning:") {
            return .warning
        }
        if lower.contains("[success]")
            || lower.contains("** archive succeeded **")
            || lower.contains("** build succeeded **")
            || lower.contains("** export succeeded **") {
            return .success
        }
        if lower.contains("[stage]") || lower.hasPrefix("=== ") {
            return .stage
        }
        return .normal
    }

    private static func applyLogLineBackgrounds(
        to storage: NSMutableAttributedString,
        text: String,
        palette: Palette
    ) {
        let nsText = text as NSString
        var index = 0
        while index < nsText.length {
            let lineRange = nsText.lineRange(for: NSRange(location: index, length: 0))
            let line = nsText.substring(with: lineRange)
            switch classifyLogLine(line) {
            case .error:
                storage.addAttribute(.backgroundColor, value: palette.errorBackground, range: lineRange)
            case .warning:
                storage.addAttribute(.backgroundColor, value: palette.warningBackground, range: lineRange)
            case .stage:
                storage.addAttribute(.backgroundColor, value: palette.stageBackground, range: lineRange)
            case .success, .normal:
                break
            }
            index = NSMaxRange(lineRange)
        }
    }

    private static func applyLogLineStyling(
        to attr: NSMutableAttributedString,
        text: String,
        font: NSFont,
        boldFont: NSFont,
        palette: Palette
    ) {
        let nsText = text as NSString
        var index = 0
        while index < nsText.length {
            let lineRange = nsText.lineRange(for: NSRange(location: index, length: 0))
            let line = nsText.substring(with: lineRange)

            switch classifyLogLine(line) {
            case .error:
                attr.addAttributes([
                    .foregroundColor: palette.errorText,
                    .font: boldFont,
                    .backgroundColor: palette.errorBackground
                ], range: lineRange)
            case .warning:
                attr.addAttributes([
                    .foregroundColor: palette.warningText,
                    .font: font,
                    .backgroundColor: palette.warningBackground
                ], range: lineRange)
            case .success:
                attr.addAttributes([
                    .foregroundColor: palette.successText,
                    .font: boldFont
                ], range: lineRange)
            case .stage:
                attr.addAttributes([
                    .foregroundColor: palette.stageText,
                    .font: boldFont,
                    .backgroundColor: palette.stageBackground
                ], range: lineRange)
            case .normal:
                break
            }

            // Dim leading [HH:mm:ss] timestamp
            if let tsRegex = timestampRegex,
               let match = tsRegex.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) {
                let globalRange = NSRange(location: lineRange.location + match.range.location, length: match.range.length)
                if NSMaxRange(globalRange) <= attr.length {
                    attr.addAttributes([
                        .foregroundColor: palette.timestampText,
                        .font: font
                    ], range: globalRange)
                }
            }

            index = NSMaxRange(lineRange)
        }
    }

    private static func applySearchHighlights(
        to attr: NSMutableAttributedString,
        text: String,
        query: String,
        palette: Palette
    ) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let nsText = text as NSString
        var searchRange = NSRange(location: 0, length: nsText.length)
        var matchCount = 0
        while searchRange.location < nsText.length && matchCount < 2_000 {
            let found = nsText.range(of: trimmed, options: [.caseInsensitive], range: searchRange)
            if found.location == NSNotFound || found.length == 0 {
                break
            }
            attr.addAttribute(.backgroundColor, value: palette.searchMatchBackground, range: found)
            let nextLoc = NSMaxRange(found)
            searchRange = NSRange(location: nextLoc, length: nsText.length - nextLoc)
            matchCount += 1
        }
    }

    private static let keywordRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\b(import|struct|class|enum|protocol|extension|func|var|let|return|if|else|guard|switch|case|default|for|while|in|try|catch|throw|throws|async|await|public|private|internal|fileprivate|open|final|static|override|init|deinit|self|super|true|false|nil|null|void|int|double|float|bool|const|export|function|interface|implementation|end|property|synthesize|dynamic|nonatomic|strong|weak|copy|readonly|YES|NO|typedef|using|namespace|virtual|abstract|local|then)\b"#
    )
    private static let attributeRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"@[A-Za-z_][A-Za-z0-9_]*"#
    )
    private static let numberRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\b(?:0x[0-9a-fA-F]+|\d+(?:\.\d+)?)\b"#
    )
    private static let stringRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"@"[^"\n]*"|"[^"\n]*"|'[^'\n]*'"#
    )
    private static let commentRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"//[^\n]*|/\*[\s\S]*?\*/"#
    )

    private static func applyCodeSyntaxHighlighting(
        to attr: NSMutableAttributedString,
        nsText: NSString,
        fullRange: NSRange,
        languageHint: String?,
        boldFont: NSFont,
        palette: Palette
    ) {
        if let regex = keywordRegex {
            for match in regex.matches(in: nsText as String, range: fullRange) {
                attr.addAttributes([
                    .foregroundColor: palette.keyword,
                    .font: boldFont
                ], range: match.range)
            }
        }
        if let regex = attributeRegex {
            for match in regex.matches(in: nsText as String, range: fullRange) {
                attr.addAttribute(.foregroundColor, value: palette.attribute, range: match.range)
            }
        }
        if let regex = numberRegex {
            for match in regex.matches(in: nsText as String, range: fullRange) {
                attr.addAttribute(.foregroundColor, value: palette.number, range: match.range)
            }
        }
        if let regex = stringRegex {
            for match in regex.matches(in: nsText as String, range: fullRange) {
                attr.addAttribute(.foregroundColor, value: palette.stringLiteral, range: match.range)
            }
        }
        if let regex = commentRegex {
            for match in regex.matches(in: nsText as String, range: fullRange) {
                attr.addAttributes([
                    .foregroundColor: palette.comment,
                    .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
                ], range: match.range)
            }
        }
    }
}

@MainActor
final class LineNumberRulerView: NSRulerView {
    weak var textView: NSTextView?
    var highlightedLine: Int?
    var isDark: Bool = false

    init(textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
        self.clientView = textView
        self.ruleThickness = 46
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTextOrBoundsChanged(_:)),
            name: NSText.didChangeNotification,
            object: textView
        )
        if let clipView = textView.enclosingScrollView?.contentView {
            clipView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleTextOrBoundsChanged(_:)),
                name: NSView.boundsDidChangeNotification,
                object: clipView
            )
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func handleTextOrBoundsChanged(_ notification: Notification) {
        needsDisplay = true
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        let gutterBg = isDark
            ? NSColor(calibratedRed: 0.047, green: 0.063, blue: 0.094, alpha: 1.0) // #0C1018
            : NSColor(calibratedRed: 0.953, green: 0.961, blue: 0.976, alpha: 1.0) // #F3F5F9
        gutterBg.setFill()
        rect.fill()

        let sepColor = isDark
            ? NSColor.white.withAlphaComponent(0.08)
            : NSColor.black.withAlphaComponent(0.08)
        sepColor.setStroke()
        let border = NSBezierPath()
        border.move(to: NSPoint(x: bounds.maxX - 0.5, y: rect.minY))
        border.line(to: NSPoint(x: bounds.maxX - 0.5, y: rect.maxY))
        border.lineWidth = 1
        border.stroke()

        guard let textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else {
            return
        }

        let content = textView.string as NSString
        guard content.length > 0 else { return }

        let visibleRect = scrollView?.contentView.bounds ?? textView.visibleRect
        let glyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: textContainer)
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)

        var lineNumber = 1
        if charRange.location > 0 {
            let prefix = content.substring(to: charRange.location)
            lineNumber += prefix.filter { $0 == "\n" }.count
        }

        let font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        let normalAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: isDark ? NSColor.white.withAlphaComponent(0.40) : NSColor.black.withAlphaComponent(0.42)
        ]
        let highlightAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .bold),
            .foregroundColor: NSColor.controlAccentColor
        ]

        var index = charRange.location
        let maxLoc = NSMaxRange(charRange)
        while index <= maxLoc && index < content.length {
            let lineRange = content.lineRange(for: NSRange(location: index, length: 0))
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: lineRange.location)
            var lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil, withoutAdditionalLayout: true)
            lineRect.origin.y += textView.textContainerOrigin.y - visibleRect.origin.y

            if highlightedLine == lineNumber {
                NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.18 : 0.13).setFill()
                NSRect(x: 0, y: lineRect.origin.y, width: bounds.width - 1, height: lineRect.height).fill()
                NSColor.controlAccentColor.setFill()
                NSRect(x: bounds.width - 2.5, y: lineRect.origin.y, width: 2.0, height: lineRect.height).fill()
            }

            let label = "\(lineNumber)" as NSString
            let attrs = (highlightedLine == lineNumber) ? highlightAttrs : normalAttrs
            let size = label.size(withAttributes: attrs)
            let drawPoint = NSPoint(
                x: bounds.width - size.width - 7,
                y: lineRect.origin.y + (lineRect.height - size.height) / 2.0
            )
            label.draw(at: drawPoint, withAttributes: attrs)

            lineNumber += 1
            let next = NSMaxRange(lineRange)
            if next <= index { break }
            index = next
        }
    }
}
