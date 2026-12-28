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
    private var folderPickerController: NoteSwitcherWindowController?
    private(set) var isFolderPickerPresented = false
    private(set) var folderFocusRevision = 0
    /// Every folder in the vault, read when the picker opens.
    private(set) var allFolders: [String] = []
    var folderSelection: String?
    var folderQuery = "" { didSet { if folderQuery != oldValue { folderSelection = visibleFolders.first } } }
    let propertiesPanel = PropertiesPanelModel()
    /// Bumped when the vault catalog changes, so link chips and suggestions redraw.
    private(set) var catalogRevision = 0
    private var catalogUpdateTask: Task<Void, Never>?
    /// Notes made or edited elsewhere (Obsidian, iCloud from the iPhone) show up as they arrive.
    @ObservationIgnored private var folderWatcher: FolderWatcher?

    init() {
        let vault = VaultPreferences.load()
        VaultContext.shared.configure(vault)
        store = NotesFeatureStore(repository: VaultContext.shared.makeRepository())
        self.vault = vault
        configureNoteCreation(for: vault)
        VaultContext.shared.onCatalogChanged = { [weak self] in self?.catalogRevision &+= 1 }
        store.onFileMoved = { VaultContext.shared.fileMoved(from: $0, to: $1, source: $2) }
        store.onUnnamedChange = { VaultPreferences.setUnnamedNote($0?.path) }
        store.onDirectoryChange = { [weak self] _ in self?.watchFolder() }
        Task { [weak self] in
            guard let self else { return }
            _ = await store.start()
            watchFolder()
            if let path = VaultPreferences.unnamedNote() { store.resumeUnnamed(URL(fileURLWithPath: path)) }
            if store.activeID == nil { _ = await store.create() }
        }
    }

    private func watchFolder() {
        folderWatcher?.stop()
        folderWatcher = FolderWatcher(folder: store.notesDirectory) { [weak self] in self?.refreshFromDisk() }
    }

    private func refreshFromDisk() {
        Task { await store.refreshFromDisk() }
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
        let repository = VaultContext.shared.makeRepository()
        Task { await store.relocate(to: repository) }
    }

    private func configureNoteCreation(for vault: ObsidianVault?) {
        if let vault {
            store.noteFactory = { vault.newNote(vault.defaultKind) }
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

    // MARK: - Folders

    /// The folder Noot shows, as a vault path; `""` is the vault itself.
    var currentFolder: String? {
        guard let vault else { return nil }
        return vault.noteFolderPath(VaultContext.shared.settings)
    }

    var folderLabel: String { currentFolder.map(folderName) ?? "~/Noot" }

    func folderName(_ path: String) -> String {
        path.isEmpty ? vault?.name ?? "Vault" : (path as NSString).lastPathComponent
    }

    var visibleFolders: [String] {
        let query = folderQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return allFolders }
        return allFolders.compactMap { path -> (String, Int)? in
            // A folder's own name counts for more than the path it sits under.
            if let match = FuzzyMatch.match(query: query, candidate: folderName(path)) { return (path, match.score + 50) }
            return FuzzyMatch.match(query: query, candidate: path).map { (path, $0.score) }
        }
        .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.count < $1.0.count }
        .map(\.0)
    }

    func toggleFolderPicker() {
        guard !isFolderPickerPresented else { return closeFolderPicker() }
        guard let vault else { return }
        closeSwitcher(focusEditor: false)
        windowController?.endPropertyEditing()
        folderQuery = ""
        allFolders = [currentFolder ?? ""]
        folderSelection = currentFolder
        isFolderPickerPresented = true
        if folderPickerController == nil {
            folderPickerController = NoteSwitcherWindowController(
                chords: [
                    "\r": { [weak self] in self?.moveNoteToSelectedFolder() },
                    "w": { [weak self] in self?.closeFolderPicker() }
                ],
                isPresented: { [weak self] in self?.isFolderPickerPresented == true },
                dismiss: { [weak self] in self?.closeFolderPicker(focusEditor: $0) }
            ) { FolderPickerView(onContentHeight: $0).environment(self) }
        }
        if let folderPickerController { windowController?.presentSwitcher(folderPickerController) }
        folderFocusRevision &+= 1
        Task {
            allFolders = await Task.detached(priority: .userInitiated) { vault.folders() }.value
            if folderSelection.map({ !visibleFolders.contains($0) }) ?? true { folderSelection = visibleFolders.first }
        }
    }

    func closeFolderPicker(focusEditor: Bool = true) {
        guard isFolderPickerPresented else { return }
        isFolderPickerPresented = false
        folderPickerController?.hide()
        if focusEditor { windowController?.focusEditor() }
    }

    func moveFolderSelection(by offset: Int) {
        let folders = visibleFolders
        guard !folders.isEmpty else { return }
        let index = folders.firstIndex { $0 == folderSelection } ?? 0
        folderSelection = folders[(index + offset + folders.count) % folders.count]
    }

    /// Shows a folder, and makes new notes there, until another is chosen.
    func showFolder(_ path: String) {
        closeFolderPicker()
        guard var vault, path != currentFolder else { return }
        // Back in Obsidian's own folder there is nothing to override, so Noot follows it again.
        vault.overrides.noteFolder = path == vault.obsidianNoteFolder(vault.readSettings()) ? nil : path
        useVault(vault)
    }

    func moveNoteToSelectedFolder() {
        if let folder = folderSelection { moveNote(to: folder) }
    }

    func moveNote(to path: String) {
        guard let vault, hasActiveNote, path != currentFolder else { return NSSound.beep() }
        closeFolderPicker()
        Task {
            if await !store.moveActiveNote(to: vault.url(forVaultPath: path, directory: true)) { NSSound.beep() }
        }
    }

    /// Clipboard capture in vault mode: a new note holding the text, the open note untouched.
    func captureToNewNote(_ text: String) async -> Bool {
        guard let vault else { return false }
        let directory = VaultContext.shared.notesDirectory
        let created = await Task.detached(priority: .userInitiated) { () -> Bool in
            var fresh = vault.newNote(vault.defaultKind)
            let body = fresh.source as NSString
            let caret = min(fresh.caret ?? body.length, body.length)
            let source = body.replacingCharacters(in: NSRange(location: caret, length: 0), with: text)
            // Complete as captured, so a standard note is named straight away.
            if fresh.namesItself, let name = NoteTitle.fileName(for: source) { fresh.title = name }
            return (try? NotesRepository(notesDirectory: directory).create(title: fresh.title, source: source)) != nil
        }.value
        if created { _ = await store.reload() }
        return created
    }

    func attach(window: NotesWindowController) {
        windowController = window
    }

    func show() {
        windowController?.show(focusEditor: true)
        refreshFromDisk()
    }
    func show(atMouse: Bool) {
        refreshFromDisk()
        windowController?.show(focusEditor: true)
        if atMouse { windowController?.moveToMouse() }
    }
    func hide() {
        closeSwitcher(focusEditor: false)
        closeFolderPicker(focusEditor: false)
        closeHeadingMenu()
        windowController?.endPropertyEditing()
        windowController?.hide(restoreFocus: true)
        Task { await store.nameActiveNote() }
    }
    func toggle() {
        if windowController?.isVisible == true { hide() } else { show() }
    }

    /// Nil makes the kind set for ⌘N. Without a vault there is only one kind.
    func createNote(_ kind: NewNoteKind? = nil) {
        windowController?.endPropertyEditing()
        let vault = vault
        let factory: (@Sendable () -> NewNote)? = vault.flatMap { vault in kind.map { kind in { vault.newNote(kind) } } }
        Task { _ = await store.create(with: factory); switcherSelection = store.activeID }
    }

    /// ⇧⌘N: whichever kind ⌘N does not make.
    func createOtherNote() { createNote(vault?.defaultKind.other) }

    var createNoteHelp: String {
        guard let kind = vault?.defaultKind else { return "Create Note  ⌘N" }
        return "\(kind.title)  ⌘N\n\(kind.other.title)  ⇧⌘N"
    }

    func showSettingsMenu() { windowController?.showSettingsMenu() }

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
        closeFolderPicker(focusEditor: false)
        isSwitcherPresented = true
        if switcherController == nil { switcherController = makeSwitcherController() }
        if let switcherController { windowController?.presentSwitcher(switcherController) }
        switcherFocusRevision &+= 1
    }
    private func makeSwitcherController() -> NoteSwitcherWindowController {
        let dismiss: () -> Void = { [weak self] in self?.closeSwitcher() }
        return NoteSwitcherWindowController(
            // The note window is not key while this is up, so its dismissal chords have to work here.
            chords: ["n": { [weak self] in self?.createNote() }, "w": dismiss, "p": dismiss],
            isPresented: { [weak self] in self?.isSwitcherPresented == true },
            dismiss: { [weak self] in self?.closeSwitcher(focusEditor: $0) }
        ) { NoteSwitcherView(onContentHeight: $0).environment(self) }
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
