import Foundation

@MainActor
@Observable
final class NotesFeatureStore {
    enum Issue: Sendable {
        case load(NotesRepository.Failure)
        case save(NotesRepository.Failure)
        case operation(NotesRepository.Failure)
    }

    private(set) var summaries: [NoteSummary] = []
    private(set) var activeID: NoteID?
    private(set) var source = ""
    private(set) var editorEpoch = 0
    private(set) var isDirty = false
    private(set) var isLoaded = false
    private(set) var searchQuery = ""
    private(set) var searchResults: [NoteSearchResult] = []
    private(set) var isSearching = false
    /// Derived from the live draft, not the last listing, so an unnamed note titles itself as typed.
    var activeTitle: String {
        guard let activeID else { return "Notes" }
        let title =
            summaries.first(where: { $0.id == activeID })?.title
            ?? URL(fileURLWithPath: activeID.rawValue).deletingPathExtension().lastPathComponent
        guard repository.showsFirstLine(title) else { return title }
        return NoteTitle.firstLine(of: source) ?? title
    }
    var activeFileURL: URL? { activeID.map(repository.fileURL(for:)) }
    private(set) var notesDirectory: URL {
        didSet { if notesDirectory != oldValue { onDirectoryChange?(notesDirectory) } }
    }
    @ObservationIgnored var onDirectoryChange: ((URL) -> Void)?
    var onIssue: ((Issue) -> Void)?
    /// Names and fills a new note (an Obsidian unique note); nil makes an empty `Untitled`.
    var noteFactory: (@Sendable () -> NewNote)?
    /// Whether a new note still exactly as created is trashed once you move on from it.
    var discardsUntouchedNotes = false
    /// The caret for the note `create` just opened; cleared by the next note applied.
    private(set) var initialCaret: Int?
    /// The note `create` made and the source it was made with, until it is edited or left.
    @ObservationIgnored private var freshNote: (id: NoteID, source: String)?

    /// A standard note that has not taken its name from its text yet.
    @ObservationIgnored private(set) var unnamedNote: NoteID? {
        didSet { if unnamedNote != oldValue { onUnnamedChange?(unnamedNote.map(repository.fileURL(for:))) } }
    }
    @ObservationIgnored var onUnnamedChange: ((URL?) -> Void)?
    /// A note's file got another name or folder: where it was, where it is, and its text.
    @ObservationIgnored var onFileMoved: ((_ from: URL, _ to: URL, _ source: String) -> Void)?

    private var repository: NotesRepository
    private let loadSelection: @Sendable () -> NoteID?
    private let saveSelection: @Sendable (NoteID?) -> Void
    @ObservationIgnored private var saveDebounce: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var searchWorker: Task<[NoteSearchResult], Never>?
    private var saveFailed = false
    /// A folder change that waits on a draft the old folder could not take yet.
    @ObservationIgnored private var pendingRelocation: NotesRepository?
    private var searchGeneration = 0
    @ObservationIgnored private var sourceRevision = 0
    /// Files being created, renamed or removed by Noot itself, and how many ever were.
    @ObservationIgnored private var mutationsInFlight = 0
    @ObservationIgnored private var mutationRevision = 0
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var refreshAgain = false

    init(
        repository: NotesRepository,
        loadSelection: @escaping @Sendable () -> NoteID? = { nil },
        saveSelection: @escaping @Sendable (NoteID?) -> Void = { _ in }
    ) {
        self.repository = repository
        self.loadSelection = loadSelection
        self.saveSelection = saveSelection
        notesDirectory = repository.notesDirectory
    }

    deinit {
        saveDebounce?.cancel()
        searchTask?.cancel()
        searchWorker?.cancel()
        refreshTask?.cancel()
    }

    func start() async -> Bool {
        if let saveTask { await saveTask.value }
        return await reload()
    }

    /// Moves to another folder once the open draft is saved where it was, then the new one lists.
    func relocate(to repository: NotesRepository) async {
        pendingRelocation = nil
        guard repository.notesDirectory != notesDirectory else {
            // Same folder, but what counts as a unique note's name may have changed.
            self.repository = repository
            if isLoaded { _ = await reload() }
            return
        }
        guard await flush() else {
            pendingRelocation = repository
            return
        }
        cancelSearch()
        await leaveActiveNote(for: nil)
        unnamedNote = nil
        self.repository = repository
        notesDirectory = repository.notesDirectory
        guard isLoaded else { return }
        // Cleared first, so a folder that fails to load leaves no old note to save into it.
        apply(nil, summaries: [])
        _ = await reload(preferredID: nil)
    }

    func reload() async -> Bool {
        await reload(preferredID: activeID ?? loadSelection())
    }

    /// Catches up with changes made outside Noot: new notes are listed, and the open note shows
    /// its new text. It never switches notes, unless the open one is gone, and never touches a draft.
    func refreshFromDisk() async {
        guard isLoaded else { return }
        if let refreshTask {
            // One at a time; a change that lands meanwhile gets a round of its own.
            refreshAgain = true
            return await refreshTask.value
        }
        let task = Task { [weak self] in
            repeat {
                self?.refreshAgain = false
                // Noot's own typing, saving and renaming go first, then the folder is read again.
                for _ in 0..<20 {
                    guard let self, await !self.refreshOnce() else { break }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            } while self?.refreshAgain == true
            self?.refreshTask = nil
        }
        refreshTask = task
        await task.value
    }

    /// False when Noot was busy with the files itself, so what was read may already be old.
    private func refreshOnce() async -> Bool {
        guard mutationsInFlight == 0, saveTask == nil, !isDirty || saveFailed else { return false }
        let repository = repository
        let id = activeID
        let open = source
        let known = Set(summaries.map(\.id))
        let epoch = editorEpoch
        let revision = sourceRevision
        let mutation = mutationRevision
        let readsOpenNote = !isDirty
        let result = await detached { () -> ([NoteSummary], NoteDocument?, Bool) in
            var summaries = try repository.list()
            guard readsOpenNote, let id else { return (summaries, nil, false) }
            if !summaries.contains(where: { $0.id == id }) {
                // Sync can take a file away for a moment while it replaces it.
                Thread.sleep(forTimeInterval: 0.5)
                summaries = try repository.list()
            }
            if summaries.contains(where: { $0.id == id }) {
                return (summaries, try? repository.load(id), false)
            }
            // Renamed elsewhere: a new file with the same text is the same note.
            let renamed = open.isEmpty ? nil : summaries.lazy.filter { !known.contains($0.id) }
                .compactMap { try? repository.load($0.id) }.first { $0.source == open }
            return (summaries, try renamed ?? summaries.first.map { try repository.load($0.id) }, true)
        } recover: {
            repository.notesDirectory
        }
        guard mutationsInFlight == 0, mutation == mutationRevision, saveTask == nil,
            epoch == editorEpoch, id == activeID, revision == sourceRevision,
            repository.notesDirectory == notesDirectory
        else { return false }
        // A folder that cannot be read just now keeps what is shown; the next change tries again.
        guard case .success(let (listed, document, isGone)) = result else { return true }
        if isGone {
            if id == unnamedNote { unnamedNote = nil }
            if id == freshNote?.id { freshNote = nil }
            if let id, let document, document.source == open, !open.isEmpty {
                // Same text under a new name: keep the caret and undo history.
                summaries = listed
                activeID = document.id
                saveSelection(document.id)
                onFileMoved?(repository.fileURL(for: id), repository.fileURL(for: document.id), open)
            } else {
                apply(document, summaries: listed)
            }
        } else if let document, document.source != source {
            apply(document, summaries: listed)
        } else if listed != summaries {
            summaries = listed
        }
        return true
    }

    func updateSource(_ updated: String) {
        guard activeID != nil, updated != source else { return }
        initialCaret = nil
        source = updated
        sourceRevision &+= 1
        isDirty = true
        saveFailed = false
        scheduleSave()
    }

    @discardableResult
    func retrySave() async -> Bool {
        saveFailed = false
        return await flush()
    }

    /// The one place a write starts, so a debounced save and a flush can never overlap on one file.
    @discardableResult
    func flush() async -> Bool {
        saveDebounce?.cancel()
        saveDebounce = nil
        // Two rounds: one for a write already in flight, one for an edit that landed while it ran.
        for _ in 0..<2 {
            if let saveTask {
                await saveTask.value
                continue
            }
            guard isDirty, !saveFailed else { break }
            let task = Task { [weak self] in
                await self?.write()
                self?.saveTask = nil
            }
            saveTask = task
            await task.value
        }
        return !isDirty
    }

    @discardableResult
    func create(with custom: (@Sendable () -> NewNote)? = nil) async -> Bool {
        guard await flush() else { return false }
        cancelSearch()
        await leaveActiveNote(for: nil)
        let repository = repository
        let factory = custom ?? noteFactory
        let result = await mutating {
            let fresh = factory?() ?? NewNote(title: NoteTitle.untitled, source: "", caret: nil)
            let document = try repository.create(title: fresh.title, source: fresh.source)
            return (document, try repository.list(), fresh.caret, fresh.namesItself)
        } recover: {
            repository.notesDirectory
        }
        switch result {
        case .success(let payload):
            apply(payload.0, summaries: payload.1)
            initialCaret = payload.2 ?? (payload.0.source as NSString).length
            if factory != nil { freshNote = (payload.0.id, payload.0.source) }
            unnamedNote = payload.3 ? payload.0.id : nil
            return true
        case .failure(let failure):
            publish(.operation(failure))
            return false
        }
    }

    /// Writes imported notes as new files and re-lists, leaving the open draft where it was.
    func importNotes(_ notes: [NotesRepository.Incoming]) async -> Int {
        guard !notes.isEmpty else { return 0 }
        let repository = repository
        let result = await mutating {
            (try repository.importNotes(notes), try repository.list())
        } recover: {
            repository.notesDirectory
        }
        switch result {
        case .success(let payload):
            summaries = payload.1
            return payload.0
        case .failure(let failure):
            publish(.operation(failure))
            return 0
        }
    }

    @discardableResult
    func select(
        _ id: NoteID,
        permitsApply: @MainActor () -> Bool = { true }
    ) async -> Bool {
        guard id != activeID else { return true }
        guard await flush() else { return false }
        guard permitsApply() else { return false }
        cancelSearch()
        await leaveActiveNote(for: id)
        let repository = repository
        let result = await detached {
            try repository.load(id)
        } recover: {
            repository.fileURL(for: id)
        }
        guard permitsApply(), !Task.isCancelled else { return false }
        switch result {
        case .success(let document):
            apply(document, summaries: summaries)
            return true
        case .failure(let failure):
            publish(.load(failure))
            return false
        }
    }

    @discardableResult
    func rename(_ id: NoteID, to title: String) async -> NoteID? {
        guard await flush() else { return nil }
        cancelSearch()
        let repository = repository
        let result = await mutating {
            let renamed = try repository.rename(id: id, title: title)
            return (renamed, try repository.list())
        } recover: {
            repository.fileURL(for: id)
        }
        switch result {
        case .success(let payload):
            summaries = payload.1
            // Named now, by hand or by its text: from here on the name stays.
            if id == unnamedNote { unnamedNote = nil }
            if id == freshNote?.id { freshNote = nil }
            if id == activeID {
                activeID = payload.0
                saveSelection(payload.0)
                if payload.0 != id {
                    onFileMoved?(repository.fileURL(for: id), repository.fileURL(for: payload.0), source)
                }
            }
            return payload.0
        case .failure(let failure):
            publish(.operation(failure))
            return nil
        }
    }

    /// Files the open note into another folder; the newest note left here opens in its place.
    @discardableResult
    func moveActiveNote(to folder: URL) async -> Bool {
        guard await flush() else { return false }
        await nameActiveNote()
        guard let id = activeID else { return false }
        cancelSearch()
        let repository = repository
        let source = source
        let result = await mutating {
            let destination = try repository.move(id: id, to: folder)
            let summaries = try repository.list()
            return (destination, try summaries.first.map { try repository.load($0.id) }, summaries)
        } recover: {
            repository.fileURL(for: id)
        }
        switch result {
        case .success(let payload):
            freshNote = nil
            if id == unnamedNote { unnamedNote = nil }
            apply(payload.1, summaries: payload.2)
            onFileMoved?(repository.fileURL(for: id), payload.0, source)
            return true
        case .failure(let failure):
            publish(.operation(failure))
            return false
        }
    }

    /// Picks up a standard note left unnamed when Noot last quit.
    func resumeUnnamed(_ file: URL) {
        let id = NoteID(rawValue: file.lastPathComponent)
        guard repository.fileURL(for: id).standardizedFileURL == file.standardizedFileURL,
            summaries.contains(where: { $0.id == id })
        else { return onUnnamedChange?(nil) ?? () }
        unnamedNote = id
    }

    /// Gives a standard note the name its text suggests. Once: links to it survive later edits.
    func nameActiveNote() async {
        guard let id = unnamedNote, id == activeID else { return }
        // Still only the template: its heading is not this note's name.
        if let fresh = freshNote, fresh.id == id, fresh.source == source { return }
        guard let name = NoteTitle.fileName(for: source) else { return }
        _ = await rename(id, to: name)
    }

    private func leaveActiveNote(for next: NoteID?) async {
        guard next == nil || next != activeID else { return }
        await nameActiveNote()
        await discardUntouchedNote(leavingFor: next)
    }

    @discardableResult
    func trash(_ id: NoteID) async -> Bool {
        guard await flush() else { return false }
        let repository = repository
        let replacesActive = id == activeID
        let result = await mutating {
            try repository.trash(id: id)
            let summaries = try repository.list()
            let successor = replacesActive ? summaries.first : nil
            return (try successor.map { try repository.load($0.id) }, summaries)
        } recover: {
            repository.fileURL(for: id)
        }
        switch result {
        case .success(let payload):
            cancelSearch()
            if id == unnamedNote { unnamedNote = nil }
            // An empty collection is a legal resting state; only creating brings a note back.
            if replacesActive {
                apply(payload.0, summaries: payload.1)
            } else {
                summaries = payload.1
            }
            return true
        case .failure(let failure):
            publish(.operation(failure))
            return false
        }
    }

    func updateSearchQuery(_ updated: String) {
        searchQuery = updated
        searchTask?.cancel()
        searchWorker?.cancel()
        searchGeneration &+= 1
        let generation = searchGeneration
        let query = NoteSearch.Query(updated)
        guard !query.isEmpty else {
            searchResults = []
            isSearching = false
            searchTask = nil
            searchWorker = nil
            return
        }
        isSearching = true
        // The previous query's rows must not linger under the new query text.
        searchResults = []
        let repository = repository
        let summaries = summaries
        searchTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(120))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            let worker = Task.detached(priority: .userInitiated) {
                repository.search(query, summaries: summaries)
            }
            self.searchWorker = worker
            let results = await worker.value
            guard !Task.isCancelled, generation == self.searchGeneration else { return }
            self.searchResults = results
            self.isSearching = false
            self.searchWorker = nil
            self.searchTask = nil
        }
    }

    func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        searchWorker?.cancel()
        searchWorker = nil
        searchGeneration &+= 1
        searchQuery = ""
        searchResults = []
        isSearching = false
    }

    /// Never cancels an in-flight write; every caller flushes first.
    func stop() {
        saveDebounce?.cancel()
        saveDebounce = nil
        cancelSearch()
    }

    private func reload(preferredID: NoteID?) async -> Bool {
        let repository = repository
        let selectedID = activeID
        let epoch = editorEpoch
        let revision = sourceRevision
        let reloadSource = !isDirty
        let result = await detached {
            if reloadSource { return try repository.load(preferredID: preferredID) }
            return (try repository.list(), nil)
        } recover: {
            repository.notesDirectory
        }
        guard !Task.isCancelled else { return false }
        guard repository.notesDirectory == notesDirectory, selectedID == activeID,
            epoch == editorEpoch, revision == sourceRevision
        else { return true }
        switch result {
        case .success(let (summaries, document)):
            if reloadSource, !isDirty, saveTask == nil,
                !isLoaded || document?.id != activeID || (document?.source ?? "") != source
            {
                apply(document, summaries: summaries)
            } else {
                self.summaries = summaries
            }
            return true
        case .failure(let failure):
            publish(.load(failure))
            // Only a first load may keep the window shut; a loaded store can still show its draft.
            return isLoaded
        }
    }

    private func scheduleSave() {
        saveDebounce?.cancel()
        saveDebounce = Task { [weak self] in
            guard (try? await Task.sleep(for: .milliseconds(300))) != nil, let self else { return }
            saveDebounce = nil
            await flush()
        }
    }

    private func write() async {
        guard isDirty, let activeID else { return }
        let savedSource = source
        let repository = repository
        let result = await detached {
            try repository.save(id: activeID, source: savedSource)
            return try repository.list()
        } recover: {
            repository.fileURL(for: activeID)
        }
        switch result {
        case .success(let summaries):
            self.summaries = summaries
            isDirty = savedSource != source
            if !isDirty, let pending = pendingRelocation {
                Task { [weak self] in await self?.relocate(to: pending) }
            }
        case .failure(let failure):
            saveFailed = true
            publish(.save(failure))
        }
    }

    /// Moves a just-created note to the Trash if it is still exactly what `create` wrote,
    /// so pressing ⌘N and walking away never leaves an empty note in the stream.
    private func discardUntouchedNote(leavingFor next: NoteID?) async {
        guard let fresh = freshNote else { return }
        freshNote = nil
        guard discardsUntouchedNotes, fresh.id == activeID, fresh.id != next, !isDirty, source == fresh.source
        else { return }
        let repository = repository
        let result = await mutating {
            try repository.trash(id: fresh.id)
            return try repository.list()
        } recover: {
            repository.fileURL(for: fresh.id)
        }
        if case .success(let summaries) = result {
            self.summaries = summaries
            if fresh.id == unnamedNote { unnamedNote = nil }
        }
    }

    private func apply(_ document: NoteDocument?, summaries: [NoteSummary]) {
        initialCaret = nil
        self.summaries = summaries
        activeID = document?.id
        source = document?.source ?? ""
        editorEpoch &+= 1
        isDirty = false
        saveFailed = false
        isLoaded = true
        saveSelection(document?.id)
    }

    private func publish(_ issue: Issue) {
        onIssue?(issue)
    }

    /// `detached`, for work that adds, renames or removes files, so a refresh never acts on half of it.
    private func mutating<Value: Sendable>(
        _ work: @escaping @Sendable () throws -> Value,
        recover fileURL: @escaping @Sendable () -> URL
    ) async -> Result<Value, NotesRepository.Failure> {
        mutationsInFlight += 1
        mutationRevision &+= 1
        defer { mutationsInFlight -= 1 }
        return await detached(work, recover: fileURL)
    }

    /// Every repository call is blocking IO, so it runs off-main and reports one typed failure.
    private func detached<Value: Sendable>(
        _ work: @escaping @Sendable () throws -> Value,
        recover fileURL: @escaping @Sendable () -> URL
    ) async -> Result<Value, NotesRepository.Failure> {
        await Task.detached(priority: .utility) {
            do {
                return .success(try work())
            } catch let failure as NotesRepository.Failure {
                return .failure(failure)
            } catch {
                return .failure(.io(fileURL: fileURL(), message: error.localizedDescription))
            }
        }.value
    }
}
