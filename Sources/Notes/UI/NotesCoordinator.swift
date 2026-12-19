import AppKit
import Observation
import SwiftUI

/// Tinycast's UI coordinator, backed by Noot's file store.
@MainActor
@Observable
final class NotesCoordinator {
    let store: NotesFeatureStore
    private(set) var formatting = NoteFormatting.plain
    private(set) var characterCountLabel = "0 characters"
    private(set) var isFormattingBarExpanded = UserDefaults.standard.object(forKey: "notesFormattingBarExpanded") as? Bool ?? true
    private(set) var isHeadingMenuPresented = false
    private(set) var isSwitcherPresented = false
    private(set) var switcherFocusRevision = 0
    var headingButtonFrame = CGRect.zero
    var switcherSelection: NoteID?
    var switcherEditingID: NoteID?
    var switcherTitleDraft = ""
    private var windowController: NotesWindowController?
    private var switcherController: NoteSwitcherWindowController?
    private var headingController: NoteHeadingMenuWindowController?
    let propertiesPanel = PropertiesPanelModel()
    /// Bumped when the vault catalog changes, so link chips and suggestions redraw.
    private(set) var catalogRevision = 0
    private var catalogUpdateTask: Task<Void, Never>?

    init() {
        let vault = VaultPreferences.load()
        VaultContext.shared.configure(vault)
        store = NotesFeatureStore(repository: NotesRepository(notesDirectory: VaultContext.shared.notesDirectory))
        self.vault = vault
        configureNoteCreation(for: vault)
        VaultContext.shared.onCatalogChanged = { [weak self] in self?.catalogRevision &+= 1 }
        Task { [weak self] in
            guard let self else { return }
            _ = await store.start()
            if store.activeID == nil { _ = await store.create() }
        }
    }

    var activeTitle: String { store.activeTitle }
    var isVisible: Bool { windowController?.isVisible == true }
    var hasActiveNote: Bool { store.activeID != nil }
    var rendersMarkdown: Bool { true }
    var showsFormattingBar: Bool { rendersMarkdown }
    var editorInput: NoteEditorInput? {
        guard let id = store.activeID else { return nil }
        return NoteEditorInput(id: id, source: store.source, epoch: store.editorEpoch)
    }
    var visibleNotes: [NoteSummary] {
        store.searchQuery.isEmpty ? store.summaries : store.searchResults.map(\.summary)
    }
    var isSearching: Bool { store.isSearching }
    var searchQuery: String { store.searchQuery }
    var isRenamingSwitcherNote: Bool { switcherEditingID != nil }
    var switcherTitleDraftBinding: Binding<String> {
        Binding(get: { self.switcherTitleDraft }, set: { self.switcherTitleDraft = $0 })
    }
    var searchQueryBinding: Binding<String> {
        Binding(get: { self.store.searchQuery }, set: { self.store.updateSearchQuery($0) })
    }

    // MARK: - Properties

    /// One row per property the note has, in the note's own order; nil when it has no frontmatter.
    var propertyRows: [PropertyRowData]? {
        _ = catalogRevision
        guard let located = Frontmatter.locate(in: store.source) else { return nil }
        let types = VaultContext.shared.propertyTypes
        let catalog = VaultContext.shared.catalog
        return located.frontmatter.properties.map { property in
            PropertyRowData(
                key: property.key, value: property.value,
                type: types.type(of: property.key, value: property.value),
                profile: catalog.profile(for: property.key),
                rawYAML: (property.lines ?? []).joined(separator: "\n"))
        }
    }

    /// Writes one value back into the note's YAML as a single undo step. Only for the note the
    /// panel was showing, so a field that lets go after a note switch never writes into the next one.
    @discardableResult
    func setProperty(_ key: String, to value: Frontmatter.Value, noteID: NoteID?) -> Bool {
        guard noteID == store.activeID, let source = windowController?.editorSource,
            var frontmatter = Frontmatter.locate(in: source)?.frontmatter,
            frontmatter.set(key, to: value)
        else { return false }
        guard let edit = frontmatter.edit(for: source) else { return true }
        return windowController?.applyPropertiesEdit(range: edit.range, replacement: edit.replacement) ?? false
    }

    /// ⌘; from the text: the first empty value, else the first one the keyboard can reach.
    @discardableResult
    func focusProperties() -> Bool {
        guard let rows = propertyRows?.filter(\.isFocusable), !rows.isEmpty else { return false }
        let target = rows.first(where: \.isEmpty) ?? rows[0]
        propertiesPanel.requestFocus(target.key)
        return true
    }

    /// Tab / ⇧Tab between values; past the last one, back to the text.
    func focusNextProperty(after key: String, forward: Bool) {
        guard let rows = propertyRows?.filter(\.isFocusable), let index = rows.firstIndex(where: { $0.key == key })
        else { return focusEditorBody() }
        let next = index + (forward ? 1 : -1)
        if rows.indices.contains(next) {
            propertiesPanel.requestFocus(rows[next].key)
        } else if forward {
            focusEditorBody()
        }
    }

    func focusEditorBody() { windowController?.focusEditor() }

    /// The note as typed becomes part of the catalog after a pause, so its tags and values
    /// are suggested in the next note.
    private func scheduleCatalogUpdate() {
        guard vault != nil else { return }
        catalogUpdateTask?.cancel()
        catalogUpdateTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, !Task.isCancelled, let file = store.activeFileURL else { return }
            VaultContext.shared.updateCatalog(file: file, source: store.source)
        }
    }

    // MARK: - Obsidian vault

    /// Stored, not read through, so the title bar's Obsidian button follows a change.
    private(set) var vault: ObsidianVault? = nil

    /// Switches where notes live: a vault's unique-note folder, or `~/Noot` for nil.
    func useVault(_ vault: ObsidianVault?) {
        VaultPreferences.save(vault)
        VaultContext.shared.configure(vault)
        self.vault = vault
        configureNoteCreation(for: vault)
        let directory = VaultContext.shared.notesDirectory
        Task { await store.relocate(to: NotesRepository(notesDirectory: directory)) }
    }

    private func configureNoteCreation(for vault: ObsidianVault?) {
        if let vault {
            store.noteFactory = { vault.newNote() }
            store.discardsUntouchedNotes = VaultPreferences.discardsUntouchedNotes()
        } else {
            store.noteFactory = nil
            store.discardsUntouchedNotes = false
        }
    }

    func setDiscardsUntouchedNotes(_ value: Bool) {
        VaultPreferences.setDiscardsUntouchedNotes(value)
        store.discardsUntouchedNotes = value && vault != nil
    }

    var canOpenInObsidian: Bool { vault != nil && store.activeFileURL != nil }

    func openInObsidian() {
        guard vault != nil, let file = store.activeFileURL else { return }
        Task {
            // Obsidian should open the note as it is now, not as it was 300 ms ago.
            _ = await store.flush()
            VaultContext.shared.openInObsidian(file)
        }
    }

    /// Clipboard capture in vault mode: a new unique note holding the text, the open note untouched.
    func captureToNewNote(_ text: String) async -> Bool {
        guard let vault else { return false }
        let directory = VaultContext.shared.notesDirectory
        let created = await Task.detached(priority: .userInitiated) { () -> Bool in
            let fresh = vault.newNote()
            let body = fresh.source as NSString
            let caret = min(fresh.caret ?? body.length, body.length)
            let source = body.replacingCharacters(in: NSRange(location: caret, length: 0), with: text)
            return (try? NotesRepository(notesDirectory: directory).create(title: fresh.title, source: source)) != nil
        }.value
        if created { _ = await store.reload() }
        return created
    }

    func attach(window: NotesWindowController) {
        windowController = window
    }

    func show() { windowController?.show(focusEditor: true) }
    func show(atMouse: Bool) {
        windowController?.show(focusEditor: true)
        if atMouse { windowController?.moveToMouse() }
    }
    func hide() {
        closeSwitcher(focusEditor: false)
        closeHeadingMenu()
        windowController?.hide(restoreFocus: true)
    }
    func toggle() {
        if windowController?.isVisible == true { hide() } else { show() }
    }

    func createNote() {
        windowController?.endPropertyEditing()
        Task { _ = await store.create(); switcherSelection = store.activeID }
    }
    func updateSource(_ source: String) {
        store.updateSource(source)
        scheduleCatalogUpdate()
    }
    func updateTitle(_ title: String) {
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        var lines = store.source.components(separatedBy: "\n")
        if let index = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            let old = lines[index]
            let prefix = old.prefix { $0 == "#" || $0 == " " || $0 == "\t" }
            lines[index] = String(prefix) + value
        } else {
            lines.insert(value, at: 0)
        }
        store.updateSource(lines.joined(separator: "\n"))
    }
    func updateCharacterCount(_ input: NoteEditorInput, _ count: Int) {
        characterCountLabel = "\(count) characters"
    }
    func updateFormatting(_ input: NoteEditorInput, _ value: NoteFormatting) { formatting = value }
    func editorReady(_ editor: NoteTextView) { windowController?.editorReady(editor) }
    func format(_ action: NoteEditAction) { windowController?.format(action) }

    func toggleFormattingBar() {
        isFormattingBarExpanded.toggle()
        UserDefaults.standard.set(isFormattingBarExpanded, forKey: "notesFormattingBarExpanded")
        if !isFormattingBarExpanded { closeHeadingMenu() }
    }
    func toggleHeadingMenu() {
        isHeadingMenuPresented.toggle()
        if isHeadingMenuPresented {
            if headingController == nil { headingController = NoteHeadingMenuWindowController(coordinator: self) }
            if let headingController { windowController?.presentHeadingMenu(headingController) }
        } else { closeHeadingMenu() }
    }
    func closeHeadingMenu() {
        isHeadingMenuPresented = false
        headingController?.hide()
    }
    func chooseHeading(_ level: Int) {
        format(.setHeading(level: level))
        closeHeadingMenu()
    }

    func searchNotes() {
        isSwitcherPresented = true
        if switcherController == nil { switcherController = NoteSwitcherWindowController(coordinator: self) }
        if let switcherController { windowController?.presentSwitcher(switcherController) }
        switcherFocusRevision &+= 1
    }
    func closeSwitcher(focusEditor: Bool = true) {
        isSwitcherPresented = false
        switcherController?.hide()
        if focusEditor { windowController?.focusEditor() }
    }
    func openNotesFolder() { NSWorkspace.shared.open(store.notesDirectory) }
    func moveToTopRight() { windowController?.moveToTopRight() }
    func handleEscape() {
        if isSwitcherPresented { closeSwitcher() } else if isHeadingMenuPresented { closeHeadingMenu() } else { hide() }
    }
    func noteWindowMouseDown() { closeSwitcher(focusEditor: false) }
    func handleDeleteShortcut() -> Bool { false }

    func reconcileSwitcherSelection() {
        guard !visibleNotes.isEmpty else { switcherSelection = nil; return }
        if let selection = switcherSelection, visibleNotes.contains(where: { $0.id == selection }) { return }
        switcherSelection = visibleNotes.first?.id
    }
    func moveSwitcherSelection(by offset: Int) {
        guard !visibleNotes.isEmpty else { return }
        let index = visibleNotes.firstIndex { $0.id == switcherSelection } ?? 0
        switcherSelection = visibleNotes[(index + offset + visibleNotes.count) % visibleNotes.count].id
    }
    func selectSwitcherNote() { if let id = switcherSelection { activateSwitcherNote(id) } }
    func activateSwitcherNote(_ id: NoteID) {
        windowController?.endPropertyEditing()
        Task { _ = await store.select(id); closeSwitcher() }
    }
    func beginSwitcherRename(_ summary: NoteSummary) {
        switcherEditingID = summary.id
        switcherTitleDraft = summary.displayTitle
    }
    func commitSwitcherRename() {
        guard let id = switcherEditingID else { return }
        let title = switcherTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        switcherEditingID = nil
        guard !title.isEmpty else { return }
        Task { _ = await store.rename(id, to: title) }
    }
    func cancelSwitcherRename() { switcherEditingID = nil }
    func trash(_ id: NoteID) { Task { _ = await store.trash(id) } }
}
