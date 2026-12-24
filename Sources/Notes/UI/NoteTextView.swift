import AppKit

@MainActor
final class NoteTextView: NSTextView, InjectableTextView {
    var editorUndoManager: UndoManager?
    weak var editing: NoteTextViewEditing?
    /// True during `mouseDown`'s drag loop; revealing mid-drag would shift text under the pointer.
    private(set) var isDragSelecting = false

    /// Tracked here because the window still names this view first responder while it resigns.
    private var isFirstResponder = false
    private var keyObservers: [NotificationToken] = []

    private static let checkboxSlop: CGFloat = 3

    override var undoManager: UndoManager? { editorUndoManager }

    var isFocused: Bool { isFirstResponder && window?.isKeyWindow == true }

    private var rendersMarkdown: Bool { editing?.rendersMarkdown == true }

    /// ⌘; — focus the Properties panel. True when it took focus.
    var onFocusProperties: (() -> Bool)?

    // MARK: - Hidden frontmatter

    /// Set while the Properties panel writes its own edit, the one change allowed in the YAML.
    private var isWritingProperties = false

    /// Where the hidden frontmatter ends: the caret, selections and typing stay at or after it.
    var propertiesEnd: Int {
        guard rendersMarkdown, let storage = textStorage else { return 0 }
        return NoteFrontmatter.blockLength(in: storage.string as NSString) ?? 0
    }

    /// What the count shows: the text written, not the YAML hidden above it.
    var bodyLength: Int { max(0, (textStorage?.length ?? 0) - propertiesEnd) }

    /// The panel's edit: one undo step, the caret kept where it was in the body.
    @discardableResult
    func performPropertiesEdit(range: NSRange, replacement: String) -> Bool {
        let selection = selectedRange()
        let delta = (replacement as NSString).length - range.length
        let moved = selection.location >= NSMaxRange(range)
            ? NSRange(location: selection.location + delta, length: selection.length) : selection
        isWritingProperties = true
        defer { isWritingProperties = false }
        return performEdit(NoteEditPlan(range: range, replacement: replacement, selection: moved))
    }

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        if !isWritingProperties, editorUndoManager?.isUndoing != true, editorUndoManager?.isRedoing != true,
            affectedCharRange.location < propertiesEnd
        {
            return false
        }
        guard super.shouldChangeText(in: affectedCharRange, replacementString: replacementString) else { return false }
        if hasFinder { finder.noteClientStringWillChange() }
        return true
    }

    override func setSelectedRanges(
        _ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool
    ) {
        let end = propertiesEnd
        guard end > 0 else {
            return super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        }
        let clamped = ranges.map { value -> NSValue in
            let range = value.rangeValue
            guard range.location < end else { return value }
            let upper = max(NSMaxRange(range), end)
            return NSValue(range: NSRange(location: end, length: upper - end))
        }
        super.setSelectedRanges(clamped, affinity: affinity, stillSelecting: stillSelecting)
    }

    /// One undoable replacement that reaches `textDidChange`, so autosave and restyling see it.
    @discardableResult
    func performEdit(_ plan: NoteEditPlan) -> Bool {
        breakUndoCoalescing()
        guard let textStorage, shouldChangeText(in: plan.range, replacementString: plan.replacement)
        else { return false }
        textStorage.replaceCharacters(in: plan.range, with: plan.replacement)
        didChangeText()
        setSelectedRange(plan.selection)
        breakUndoCoalescing()
        return true
    }

    func replaceUnchangedSelection(
        with text: String, source: String, range: NSRange
    ) -> Bool {
        guard isEditable, range.length > 0, string == source, selectedRange() == range else {
            return false
        }
        return performEdit(
            NoteEditPlan(
                range: range, replacement: text,
                selection: NSRange(location: range.location + (text as NSString).length, length: 0)))
    }

    /// The formatting bar's way in: the same plan, gate and undo step as the matching chord.
    func format(_ action: NoteEditAction) {
        perform(action)
    }

    // MARK: - Find

    /// Noot's own finder, so ⌘F searches the body and never the hidden YAML.
    private lazy var finderClient = NoteFinderClient(textView: self)
    private lazy var finder: NSTextFinder = {
        let finder = NSTextFinder()
        finder.client = finderClient
        finder.findBarContainer = enclosingScrollView
        // As the built-in finder had it: incremental search off (NSTextView's default).
        finder.isIncrementalSearchingEnabled = isIncrementalSearchingEnabled
        return finder
    }()
    private var hasFinder = false

    /// A match can be in text that is drawn as something else, so it shows its source.
    var isShowingFindMatch: Bool {
        hasFinder && selectedRange().length > 0 && enclosingScrollView?.isFindBarVisible == true
    }

    override func performTextFinderAction(_ sender: Any?) {
        guard let tag = (sender as? NSValidatedUserInterfaceItem)?.tag,
            let action = NSTextFinder.Action(rawValue: tag)
        else { return super.performTextFinderAction(sender) }
        if finder.findBarContainer == nil { finder.findBarContainer = enclosingScrollView }
        hasFinder = true
        finder.performAction(action)
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(performTextFinderAction(_:)),
            let action = NSTextFinder.Action(rawValue: item.tag)
        {
            return finder.validateAction(action)
        }
        return super.validateUserInterfaceItem(item)
    }

    override var string: String {
        get { super.string }
        set {
            if hasFinder { finder.noteClientStringWillChange() }
            super.string = newValue
        }
    }

    func find(_ action: NSTextFinder.Action) {
        let item = NSMenuItem()
        item.tag = action.rawValue
        performTextFinderAction(item)
    }

    /// The frame never gets shorter than the clip view, so only the layout knows the text's height.
    func textHeight() -> CGFloat {
        guard let textLayoutManager else { return frame.height }
        var bottom: CGFloat = 0
        textLayoutManager.enumerateTextLayoutFragments(
            from: textLayoutManager.documentRange.endLocation, options: [.reverse, .ensuresLayout]
        ) { fragment in
            bottom = fragment.layoutFragmentFrame.maxY
            return false
        }
        return bottom + textContainerInset.height * 2
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard textStorage?.length == 0 else { return }
        NSAttributedString(
            string: "Start writing…",
            attributes: [
                .font: NoteMarkdownTypography.body,
                .foregroundColor: NSColor(Theme.Colors.textTertiary)
            ]
        ).draw(at: textContainerOrigin)
    }

    // MARK: - Keys

    override func insertNewline(_ sender: Any?) {
        guard !perform(.newline) else { return }
        super.insertNewline(sender)
    }

    override func deleteBackward(_ sender: Any?) {
        guard !perform(.deleteBackward) else { return }
        super.deleteBackward(sender)
    }

    /// The `[] ` input rule; the plan writes the space itself, so the typed one is dropped.
    override func insertText(_ string: Any, replacementRange: NSRange) {
        let caret = selectedRange()
        // A note that ends at its closing `---`: the body starts on a line of its own.
        let end = propertiesEnd
        if end > 0, caret.location == end, caret.length == 0, replacementRange.location == NSNotFound,
            let storage = textStorage, end == storage.length,
            !CharacterSet.newlines.contains(Unicode.Scalar((storage.string as NSString).character(at: end - 1)) ?? " "),
            let typed = string as? String ?? (string as? NSAttributedString)?.string
        {
            super.insertText("\n" + typed, replacementRange: replacementRange)
            return
        }
        if string as? String == " ", caret.length == 0,
            replacementRange.location == NSNotFound || replacementRange == caret,
            perform(.typedSpace)
        {
            return
        }
        super.insertText(string, replacementRange: replacementRange)
    }

    override func insertTab(_ sender: Any?) {
        guard !moveBetweenCells(forward: true), !perform(.indent) else { return }
        super.insertTab(sender)
    }

    override func insertBacktab(_ sender: Any?) {
        guard !moveBetweenCells(forward: false), !perform(.outdent) else { return }
        super.insertBacktab(sender)
    }

    /// Tab and ⇧Tab in a table: the next or previous cell; Tab after the last one adds a row.
    private func moveBetweenCells(forward: Bool) -> Bool {
        guard rendersMarkdown, let markdown = editing?.markdown,
            let line = markdown.lineIndex(at: selectedRange().location),
            let table = markdown.table(containing: line)
        else { return false }
        let caret = selectedRange().location
        let cells = table.lines.filter { $0 != table.delimiterLine }.flatMap { markdown.cellRanges(line: $0) }
        // From the delimiter line, Tab goes down into the first row and ⇧Tab up into the header.
        let current = cells.lastIndex { $0.location <= caret } ?? 0
        let next = current + (forward ? 1 : -1)
        if cells.indices.contains(next) {
            setSelectedRange(cells[next])
            scrollRangeToVisible(cells[next])
        } else if forward {
            let end = NSMaxRange(markdown.lines[table.lines.upperBound].contentRange)
            let row = "\n|" + String(repeating: "  |", count: table.alignments.count)
            performEdit(
                NoteEditPlan(
                    range: NSRange(location: end, length: 0), replacement: row,
                    selection: NSRange(location: end + 3, length: 0)))
        }
        return true
    }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != frame.width
        super.setFrameSize(newSize)
        guard widthChanged else { return }
        // Next turn: restyling inside a layout pass would lay the text out from within itself.
        DispatchQueue.main.async { [weak self] in self?.editing?.widthChanged() }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else {
            return super.performKeyEquivalent(with: event)
        }
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if modifiers == .command, event.charactersIgnoringModifiers == ";", let onFocusProperties {
            if !event.isARepeat, !onFocusProperties() { NSSound.beep() }
            return true
        }
        if event.charactersIgnoringModifiers?.lowercased() == "z",
            modifiers == .command || modifiers == [.command, .shift]
        {
            guard !event.isARepeat else { return true }
            breakUndoCoalescing()
            if modifiers == .command {
                editorUndoManager?.undo()
            } else {
                editorUndoManager?.redo()
            }
            return true
        }
        guard rendersMarkdown, let action = Self.chord(for: event) else {
            return super.performKeyEquivalent(with: event)
        }
        if !event.isARepeat { perform(action) }
        return true
    }

    override func paste(_ sender: Any?) {
        guard !pasteAttachments(from: .general, at: selectedRange()) else { return }
        guard !pasteLink(from: .general) else { return }
        super.paste(sender)
    }

    // MARK: - Attachments

    private static let imageTypes: [NSPasteboard.PasteboardType] = [.png, .tiff]

    /// Files become attachments; image data does too, unless there is also text to paste.
    func pasteAttachments(from pasteboard: NSPasteboard, at range: NSRange) -> Bool {
        if let urls = pasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty
        {
            return insertEmbeds(VaultContext.shared.importFiles(urls), at: range)
        }
        guard pasteboard.string(forType: .string) == nil else { return false }
        if let png = pasteboard.data(forType: .png) {
            return insertEmbeds([VaultContext.shared.importImage(png, ext: "png")].compactMap { $0 }, at: range)
        }
        if let image = NSImage(pasteboard: pasteboard), let tiff = image.tiffRepresentation,
            let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        {
            return insertEmbeds([VaultContext.shared.importImage(png, ext: "png")].compactMap { $0 }, at: range)
        }
        return false
    }

    /// Each embed on a line of its own, so it renders as a picture; the caret lands after them.
    private func insertEmbeds(_ embeds: [String], at range: NSRange) -> Bool {
        guard !embeds.isEmpty else { return false }
        let source = string as NSString
        let atLineStart = range.location == 0 || source.character(at: range.location - 1) == 0x0A
        let replacement = (atLineStart ? "" : "\n") + embeds.joined(separator: "\n") + "\n"
        let caret = range.location + (replacement as NSString).length
        window?.makeFirstResponder(self)
        return performEdit(
            NoteEditPlan(range: range, replacement: replacement, selection: NSRange(location: caret, length: 0)))
    }

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        var types = super.acceptableDragTypes
        for type in [NSPasteboard.PasteboardType.fileURL] + Self.imageTypes where !types.contains(type) {
            types.append(type)
        }
        return types
    }

    private func isExternalAttachmentDrag(_ info: NSDraggingInfo) -> Bool {
        guard (info.draggingSource as AnyObject?) !== self else { return false }
        let pasteboard = info.draggingPasteboard
        if pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
            return true
        }
        return pasteboard.string(forType: .string) == nil && pasteboard.availableType(from: Self.imageTypes) != nil
    }

    override func dragOperation(for dragInfo: NSDraggingInfo, type: NSPasteboard.PasteboardType) -> NSDragOperation {
        isExternalAttachmentDrag(dragInfo) ? .copy : super.dragOperation(for: dragInfo, type: type)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard isExternalAttachmentDrag(sender) else { return super.performDragOperation(sender) }
        let point = convert(sender.draggingLocation, from: nil)
        let index = min(characterIndexForInsertion(at: point), (string as NSString).length)
        return pasteAttachments(from: sender.draggingPasteboard, at: NSRange(location: index, length: 0))
    }

    /// Pasting a lone URL over selected text makes a link; anything else pastes as plain text.
    func pasteLink(from pasteboard: NSPasteboard) -> Bool {
        guard let string = pasteboard.string(forType: .string) else { return false }
        return perform(.pasteURL(string))
    }

    @discardableResult
    private func perform(_ action: NoteEditAction) -> Bool {
        guard let editing, editing.rendersMarkdown, !hasMarkedText() else { return false }
        let plan = NoteMarkdownEditing.plan(
            action, source: string, selection: selectedRange(), markdown: editing.markdown)
        guard let plan else { return false }
        performEdit(plan)
        return true
    }

    /// The digit key codes, stated here so a local chord needs no Carbon.
    private enum DigitKey {
        static let zero: UInt16 = 0x1D
        static let one: UInt16 = 0x12
        static let two: UInt16 = 0x13
        static let three: UInt16 = 0x14
        static let seven: UInt16 = 0x1A
        static let eight: UInt16 = 0x1C
        static let nine: UInt16 = 0x19
    }

    /// Digits match by key code, since shifted and optioned digits vary by keyboard layout.
    private static func chord(for event: NSEvent) -> NoteEditAction? {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased()
        switch modifiers {
        case [.command]:
            switch key {
            case "b": return .toggleInline(.bold)
            case "i": return .toggleInline(.italic)
            case "e": return .toggleInline(.code)
            case "k": return .toggleLink
            default: return nil
            }
        case [.command, .shift]:
            if key == "x" { return .toggleInline(.strikethrough) }
            if key == "h" { return .toggleInline(.highlight) }
            if key == "b" { return .toggleQuote }
            switch event.keyCode {
            case DigitKey.seven: return .toggleList(.ordered)
            case DigitKey.eight: return .toggleList(.bullet)
            case DigitKey.nine: return .toggleList(.task)
            default: return nil
            }
        case [.command, .option]:
            if key == "c" { return .toggleCodeBlock }
            switch event.keyCode {
            case DigitKey.one: return .setHeading(level: 1)
            case DigitKey.two: return .setHeading(level: 2)
            case DigitKey.three: return .setHeading(level: 3)
            case DigitKey.zero: return .setHeading(level: 0)
            default: return nil
            }
        default:
            return nil
        }
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        guard rendersMarkdown else { return super.mouseDown(with: event) }
        guard !toggleTask(atContainerPoint: containerPoint(for: event)) else { return }
        guard !clickTable(event) else { return }
        isDragSelecting = true
        super.mouseDown(with: event)
        isDragSelecting = false
        editing?.dragSelectionEnded()
    }

    /// A drawn table row under a point, the point from the row's top left, and its line's start.
    func tableRow(atContainerPoint point: CGPoint) -> (row: NoteTableRow, local: CGPoint, start: Int)? {
        guard let content = textContentStorage,
            let fragment = textLayoutManager?.textLayoutFragment(for: point) as? NoteBlockLayoutFragment,
            case .table(let row) = fragment.decoration.shape,
            fragment.layoutFragmentFrame.minY...fragment.layoutFragmentFrame.maxY ~= point.y
        else { return nil }
        let start = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
        return (row, CGPoint(x: point.x, y: point.y - fragment.layoutFragmentFrame.minY), start)
    }

    /// Where a click on a drawn table puts the caret: the end of that cell's source.
    func tableCaret(atContainerPoint point: CGPoint) -> Int? {
        guard let hit = tableRow(atContainerPoint: point), !hit.row.cells.isEmpty else { return nil }
        let cells = hit.row.cells[...hit.row.column(at: hit.local.x)]
        return cells.last { $0.source != nil }?.source.map { hit.start + NSMaxRange($0) }
    }

    /// The source under a drawn cell has no width to click in, so a click is matched to its cell:
    /// a link opens, anything else starts editing there. A drag still selects as usual.
    private func clickTable(_ event: NSEvent) -> Bool {
        let point = containerPoint(for: event)
        guard event.clickCount == 1, !event.modifierFlags.contains(.shift),
            let caret = tableCaret(atContainerPoint: point),
            window?.nextEvent(matching: [.leftMouseUp, .leftMouseDragged])?.type == .leftMouseUp
        else { return false }
        if let hit = tableRow(atContainerPoint: point), let link = hit.row.link(at: hit.local) {
            _ = delegate?.textView?(self, clickedOnLink: link, at: caret)
            return true
        }
        window?.makeFirstResponder(self)
        setSelectedRange(NSRange(location: caret, length: 0))
        return true
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        if let hit = tableRow(atContainerPoint: containerPoint(for: event)) {
            (hit.row.link(at: hit.local) == nil ? NSCursor.iBeam : .pointingHand).set()
            return
        }
        guard rendersMarkdown, checkboxLine(atContainerPoint: containerPoint(for: event)) != nil else {
            return
        }
        NSCursor.arrow.set()
    }

    /// Toggles the task whose drawn box is under the point, leaving the caret where it was.
    func toggleTask(atContainerPoint point: CGPoint) -> Bool {
        guard let lineIndex = checkboxLine(atContainerPoint: point) else { return false }
        return perform(.toggleTask(lineIndex: lineIndex))
    }

    /// The source offset of the link edge a click landed on, when it is within a glyph's outer 30%.
    func linkEdge(ofLinkAt characterIndex: Int, clickedAt point: CGPoint) -> Int? {
        guard let storage = textStorage, characterIndex < storage.length else { return nil }
        var link = NSRange()
        let whole = NSRange(location: 0, length: storage.length)
        guard storage.attribute(.link, at: characterIndex, longestEffectiveRange: &link, in: whole) != nil,
            link.length > 0
        else { return nil }
        let edgeFraction: CGFloat = 0.3
        if let first = glyphFrame(at: link.location), first.minY <= point.y, point.y <= first.maxY,
            point.x <= first.minX + first.width * edgeFraction
        {
            return link.location
        }
        if let last = glyphFrame(at: NSMaxRange(link) - 1), last.minY <= point.y, point.y <= last.maxY,
            point.x >= last.maxX - last.width * edgeFraction
        {
            return NSMaxRange(link)
        }
        return nil
    }

    func containerPoint(for event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
    }

    private func checkboxLine(atContainerPoint point: CGPoint) -> Int? {
        guard let editing, let content = textContentStorage,
            let fragment = textLayoutManager?.textLayoutFragment(for: point) as? NoteBlockLayoutFragment,
            case .task(let level, _) = fragment.decoration.shape
        else { return nil }
        let firstLine = fragment.textLineFragments.first?.typographicBounds ?? .zero
        let box = NoteCheckboxGeometry.rect(
            level: level, firstLineHeight: firstLine.height,
            bodyPointSize: fragment.decoration.bodyPointSize
        ).offsetBy(dx: 0, dy: fragment.layoutFragmentFrame.minY + firstLine.minY)
        guard box.insetBy(dx: -Self.checkboxSlop, dy: -Self.checkboxSlop).contains(point) else { return nil }
        let start = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
        return editing.markdown.lineIndex(at: start)
    }

    private func glyphFrame(at characterIndex: Int) -> CGRect? {
        guard let layout = textLayoutManager, let content = textContentStorage,
            let start = content.location(content.documentRange.location, offsetBy: characterIndex),
            let end = content.location(start, offsetBy: 1),
            let range = NSTextRange(location: start, end: end)
        else { return nil }
        var frame: CGRect?
        layout.enumerateTextSegments(in: range, type: .standard, options: []) { _, segment, _, _ in
            frame = segment
            return false
        }
        return frame
    }

    // MARK: - Focus and appearance

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        isFirstResponder = true
        editing?.focusChanged()
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        isFirstResponder = false
        editing?.focusChanged()
        return true
    }

    /// The panel keeps its first responder while another app is active, so key state is focus too.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateDragTypeRegistration()
        keyObservers = []
        guard let window else { return }
        let center = NotificationCenter.default
        keyObservers = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map { name in
            let token = center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.editing?.focusChanged() }
            }
            return NotificationToken(token, center: center)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        editing?.appearanceChanged()
    }
}

/// The text view as the finder sees it: the hidden YAML is one segment of unmatchable
/// characters with a search boundary after it, so no match starts in it or runs into the body.
@MainActor
final class NoteFinderClient: NSObject, @preconcurrency NSTextFinderClient {
    private unowned let textView: NoteTextView
    /// NSTextView is a finder client in Objective-C only, so its methods are reached dynamically.
    private var client: AnyObject { textView }

    init(textView: NoteTextView) {
        self.textView = textView
    }

    override var isSelectable: Bool { textView.isSelectable }
    var isEditable: Bool { textView.isEditable }
    var allowsMultipleSelection: Bool { false }

    func stringLength() -> Int { textView.textStorage?.length ?? 0 }

    func string(
        at characterIndex: Int, effectiveRange outRange: NSRangePointer,
        endsWithSearchBoundary outFlag: UnsafeMutablePointer<ObjCBool>
    ) -> String {
        let text = (textView.textStorage?.string ?? "") as NSString
        let hidden = min(textView.propertiesEnd, text.length)
        if characterIndex < hidden {
            outRange.pointee = NSRange(location: 0, length: hidden)
            outFlag.pointee = true
            return String(repeating: "\u{FFFC}", count: hidden)
        }
        let body = NSRange(location: hidden, length: text.length - hidden)
        outRange.pointee = body
        outFlag.pointee = false
        return text.substring(with: body)
    }

    var firstSelectedRange: NSRange { textView.selectedRange() }

    var selectedRanges: [NSValue] {
        get { textView.selectedRanges }
        set { textView.selectedRanges = newValue }
    }

    func scrollRangeToVisible(_ range: NSRange) { textView.scrollRangeToVisible(range) }

    var visibleCharacterRanges: [NSValue] { (client.visibleCharacterRanges as [NSValue]?) ?? [] }

    func rects(forCharacterRange range: NSRange) -> [NSValue]? { client.rects?(forCharacterRange: range) }

    func contentView(at index: Int, effectiveCharacterRange outRange: NSRangePointer) -> NSView {
        client.contentView?(at: index, effectiveCharacterRange: outRange) ?? textView
    }

    func drawCharacters(in range: NSRange, forContentView view: NSView) {
        client.drawCharacters?(in: range, forContentView: view)
    }

    func shouldReplaceCharacters(inRanges ranges: [NSValue], with strings: [String]) -> Bool {
        client.shouldReplaceCharacters?(inRanges: ranges, with: strings) ?? false
    }

    func replaceCharacters(in range: NSRange, with string: String) {
        client.replaceCharacters?(in: range, with: string)
    }

    func didReplaceCharacters() { client.didReplaceCharacters?() }
}
