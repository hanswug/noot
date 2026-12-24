import Foundation

/// The vault Noot writes into, kept in UserDefaults. No vault means the classic `~/Noot`.
enum VaultPreferences {
    private static let pathKey = "obsidianVaultPath"
    private static let overridesKey = "obsidianVaultOverrides"
    private static let kindKey = "obsidianNewNoteKind"
    private static let unnamedKey = "obsidianUnnamedNote"
    private static let discardKey = "obsidianDiscardUntouched"

    static func load(_ defaults: UserDefaults = .standard) -> ObsidianVault? {
        guard let path = defaults.string(forKey: pathKey), !path.isEmpty else { return nil }
        var overrides = ObsidianVault.Overrides()
        if let data = defaults.data(forKey: overridesKey),
           let decoded = try? JSONDecoder().decode(ObsidianVault.Overrides.self, from: data) {
            overrides = decoded
        }
        return ObsidianVault(root: URL(fileURLWithPath: path, isDirectory: true), overrides: overrides,
                             defaultKind: defaults.string(forKey: kindKey).flatMap(NewNoteKind.init) ?? .unique)
    }

    static func save(_ vault: ObsidianVault?, _ defaults: UserDefaults = .standard) {
        guard let vault else {
            defaults.removeObject(forKey: pathKey)
            defaults.removeObject(forKey: overridesKey)
            return
        }
        defaults.set(vault.root.path, forKey: pathKey)
        defaults.set(vault.defaultKind.rawValue, forKey: kindKey)
        if let data = try? JSONEncoder().encode(vault.overrides) { defaults.set(data, forKey: overridesKey) }
    }

    /// The standard note still waiting for its name, so quitting before leaving it loses nothing.
    static func unnamedNote(_ defaults: UserDefaults = .standard) -> String? { defaults.string(forKey: unnamedKey) }

    static func setUnnamedNote(_ path: String?, _ defaults: UserDefaults = .standard) {
        defaults.set(path, forKey: unnamedKey)
    }

    /// Whether a new note left exactly as its template made it is moved to the Trash
    /// when you go to another note, so ⌘N never litters the stream. On by default.
    static func discardsUntouchedNotes(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: discardKey) as? Bool ?? true
    }

    static func setDiscardsUntouchedNotes(_ value: Bool, _ defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: discardKey)
    }
}
