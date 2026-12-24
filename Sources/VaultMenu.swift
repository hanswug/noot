import AppKit
import UniformTypeIdentifiers

/// The menu-bar "Obsidian Vault" submenu: pick the vault, see what Noot read from its
/// `.obsidian` settings, and override any of it.
extension AppDelegate {
    static let vaultMenuTitle = "Obsidian Vault"

    func makeVaultMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: Self.vaultMenuTitle, action: nil, keyEquivalent: "")
        item.submenu = NSMenu(title: Self.vaultMenuTitle)
        return item
    }

    /// Rebuilt every time the menu opens, so it always shows the vault's current settings.
    func refreshVaultMenu(_ menu: NSMenu) {
        guard let submenu = submenu(in: menu, titled: Self.vaultMenuTitle) else { return }
        submenu.removeAllItems()
        submenu.autoenablesItems = false
        let coordinator = MainActor.assumeIsolated { notesCoordinator }
        let vault = MainActor.assumeIsolated { coordinator?.vault }

        func add(_ title: String, _ action: Selector?, enabled: Bool = true, state: NSControl.StateValue = .off) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled && action != nil
            item.state = state
            submenu.addItem(item)
        }
        func info(_ title: String) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
            submenu.addItem(item)
        }

        guard let vault else {
            info("Not connected — notes live in ~/Noot")
            add("Choose Vault…", #selector(chooseVault))
            return
        }

        let settings = vault.readSettings()
        let overrides = vault.overrides
        let mark = { (overridden: Bool) in overridden ? "  (set in Noot)" : "" }
        info("Vault: \(vault.name)" + (vault.looksLikeVault ? "" : "  (no .obsidian folder)"))
        let folder = vault.noteFolderPath(settings)
        info("New notes in: \(folder.isEmpty ? "vault root" : folder)" + mark(overrides.noteFolder != nil))
        info("Unique notes named: \(vault.nameFormat(settings))" + mark(overrides.nameFormat != nil))
        let template = vault.templateURL(settings).flatMap { vault.vaultPath(of: $0) }
        info("Unique note template: \(template ?? "none")" + mark(overrides.templatePath != nil))
        let standard = vault.templateURL(settings, for: .standard).flatMap { vault.vaultPath(of: $0) }
        info("Standard note template: \(standard ?? "none")" + mark(overrides.standardTemplatePath != nil))
        let attachments = vault.attachmentFolder(settings, forNoteIn: vault.noteFolder(settings))
        info("Attachments in: \(vault.vaultPath(of: attachments) ?? "vault root")" + mark(overrides.attachmentFolder != nil))
        submenu.addItem(.separator())

        for kind in NewNoteKind.allCases {
            add("⌘N Makes a \(kind.title)", #selector(chooseNewNoteKind(_:)), state: vault.defaultKind == kind ? .on : .off)
            submenu.items.last?.representedObject = kind.rawValue
            submenu.items.last?.toolTip = kind == .unique
                ? "Named by the time, like Obsidian’s Create new unique note"
                : "Named after its first heading or line when you leave it"
        }
        submenu.addItem(.separator())

        add("Choose Notes Folder…", #selector(chooseVaultNotesFolder))
        add("Change Name Format…", #selector(chooseVaultNameFormat))
        add("Choose Unique Note Template…", #selector(chooseVaultTemplate))
        add("Choose Standard Note Template…", #selector(chooseStandardTemplate))
        add("Choose Attachments Folder…", #selector(chooseVaultAttachmentFolder))
        add("Use Obsidian’s Settings", #selector(resetVaultOverrides), enabled: overrides != .init())
        submenu.addItem(.separator())

        add("Trash Untouched New Notes", #selector(toggleDiscardUntouched),
            state: VaultPreferences.discardsUntouchedNotes() ? .on : .off)
        let canOpen = MainActor.assumeIsolated { coordinator?.canOpenInObsidian ?? false }
        add("Open Current Note in Obsidian (⌥⌘O)", #selector(openCurrentNoteInObsidian), enabled: canOpen)
        submenu.addItem(.separator())
        add("Choose Another Vault…", #selector(chooseVault))
        add("Disconnect Vault (back to ~/Noot)", #selector(disconnectVault))
    }

    // MARK: - Actions

    private var currentVault: ObsidianVault? { MainActor.assumeIsolated { notesCoordinator?.vault } }

    private func applyVault(_ vault: ObsidianVault?) {
        MainActor.assumeIsolated { notesCoordinator?.useVault(vault) }
    }

    private func pick(
        _ message: String, directories: Bool, startingAt directory: URL?, allowedExtensions: [String] = []
    ) -> URL? {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.message = message
        panel.prompt = "Choose"
        panel.canChooseDirectories = directories
        panel.canChooseFiles = !directories
        panel.canCreateDirectories = directories
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = false
        panel.directoryURL = directory
        if !allowedExtensions.isEmpty {
            panel.allowedContentTypes = allowedExtensions.compactMap { UTType(filenameExtension: $0) }
        }
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// A folder or file chosen for a vault setting has to be inside that vault.
    private func vaultPath(_ url: URL, in vault: ObsidianVault) -> String? {
        if url.standardizedFileURL.resolvingSymlinksInPath().path
            == vault.root.resolvingSymlinksInPath().path { return "" }
        guard let path = vault.vaultPath(of: url) else {
            showAlert(title: "Outside the vault", message: "Choose something inside “\(vault.name)”.")
            return nil
        }
        return path
    }

    @objc func chooseVault() {
        guard let url = pick(
            "Choose your Obsidian vault — the folder that contains .obsidian.",
            directories: true, startingAt: currentVault?.root)
        else { return }
        let vault = ObsidianVault(root: url, defaultKind: currentVault?.defaultKind ?? .unique)
        if !vault.looksLikeVault {
            let alert = NSAlert()
            alert.messageText = "“\(url.lastPathComponent)” has no .obsidian folder"
            alert.informativeText = "Noot reads the vault’s Obsidian settings to name notes, find the template and place attachments. Without them it uses its defaults. Use this folder anyway?"
            alert.addButton(withTitle: "Use Anyway")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        applyVault(vault)
        let settings = vault.readSettings()
        if settings.uniqueFolder == nil {
            showAlert(
                title: "Connected to \(vault.name)",
                message: "Obsidian’s Unique note creator has no folder set, so new notes go to the vault root. Use Obsidian Vault → Choose Notes Folder… to send them to your stream folder.")
        }
    }

    @objc func chooseVaultNotesFolder() {
        guard var vault = currentVault,
              let url = pick("Choose the folder new notes go to.", directories: true,
                             startingAt: vault.noteFolder(vault.readSettings())),
              let path = vaultPath(url, in: vault)
        else { return }
        vault.overrides.noteFolder = path
        applyVault(vault)
    }

    @objc func chooseNewNoteKind(_ sender: NSMenuItem) {
        guard var vault = currentVault, let raw = sender.representedObject as? String,
              let kind = NewNoteKind(rawValue: raw) else { return }
        vault.defaultKind = kind
        applyVault(vault)
    }

    @objc func chooseVaultTemplate() { chooseTemplate(for: .unique) }
    @objc func chooseStandardTemplate() { chooseTemplate(for: .standard) }

    private func chooseTemplate(for kind: NewNoteKind) {
        guard var vault = currentVault else { return }
        let settings = vault.readSettings()
        let start = vault.templateURL(settings, for: kind)?.deletingLastPathComponent()
            ?? settings.templatesFolder.map { vault.url(forVaultPath: $0, directory: true) } ?? vault.root
        guard let url = pick("Choose the template for new \(kind.title.lowercased())s.", directories: false,
                             startingAt: start, allowedExtensions: ["md"]),
              let path = vaultPath(url, in: vault)
        else { return }
        switch kind {
        case .unique: vault.overrides.templatePath = path
        case .standard: vault.overrides.standardTemplatePath = path
        }
        applyVault(vault)
    }

    @objc func chooseVaultAttachmentFolder() {
        guard var vault = currentVault else { return }
        let settings = vault.readSettings()
        guard let url = pick("Choose the folder pasted and dropped files go to.", directories: true,
                             startingAt: vault.attachmentFolder(settings, forNoteIn: vault.noteFolder(settings))),
              let path = vaultPath(url, in: vault)
        else { return }
        vault.overrides.attachmentFolder = path
        applyVault(vault)
    }

    @objc func chooseVaultNameFormat() {
        guard var vault = currentVault else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Name format for new notes"
        alert.informativeText = "Moment.js tokens, as in Obsidian’s Unique note creator (e.g. YYYYMMDDHHmm). Leave empty to follow Obsidian."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = vault.overrides.nameFormat ?? vault.nameFormat(vault.readSettings())
        field.placeholderString = ObsidianVault.defaultNameFormat
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let format = field.stringValue.trimmingCharacters(in: .whitespaces)
        vault.overrides.nameFormat = format.isEmpty ? nil : format
        applyVault(vault)
    }

    @objc func resetVaultOverrides() {
        guard var vault = currentVault else { return }
        vault.overrides = .init()
        applyVault(vault)
    }

    @objc func toggleDiscardUntouched() {
        let value = !VaultPreferences.discardsUntouchedNotes()
        MainActor.assumeIsolated { notesCoordinator?.setDiscardsUntouchedNotes(value) }
    }

    @objc func openCurrentNoteInObsidian() {
        MainActor.assumeIsolated { notesCoordinator?.openInObsidian() }
    }

    @objc func disconnectVault() {
        applyVault(nil)
    }
}
