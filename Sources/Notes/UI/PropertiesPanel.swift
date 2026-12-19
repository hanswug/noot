import AppKit
import SwiftUI

// MARK: - Model

/// One row of the panel: a property the note already has, with what decides how it is edited.
struct PropertyRowData: Identifiable, Equatable {
    let key: String
    let value: Frontmatter.Value
    let type: PropertyType
    let profile: VaultCatalog.ValueProfile
    /// The property's YAML as written, for a value Noot leaves to Obsidian.
    let rawYAML: String

    var id: String { key }

    enum Editor: Equatable { case text, number, date(withTime: Bool), list, checkbox, raw }

    /// The type picks the editor; a value that does not fit it is never squeezed into it.
    var editor: Editor {
        if value == .raw { return .raw }
        if case .list = value { return .list }
        switch type {
        case .multitext, .tags, .aliases: return .list
        case .checkbox:
            switch value {
            case .bool, .empty: return .checkbox
            default: return .text
            }
        case .number: return .number
        case .date: return .date(withTime: false)
        case .datetime: return .date(withTime: true)
        case .text: return .text
        }
    }

    /// The value as text, for single-value editors.
    var text: String {
        switch value {
        case .text(let text): return text
        case .bool(let flag): return flag ? "true" : "false"
        case .list(let items): return items.joined(separator: ", ")
        case .empty, .raw: return ""
        }
    }

    var items: [String] {
        switch value {
        case .list(let items): return items
        case .text(let text): return text.isEmpty ? [] : [text]
        default: return []
        }
    }

    var isEmpty: Bool {
        switch value {
        case .empty: return true
        case .text(let text): return text.isEmpty
        case .list(let items): return items.isEmpty
        default: return false
        }
    }

    /// Rows the keyboard can reach with ⌘; and Tab.
    var isFocusable: Bool {
        switch editor {
        case .raw, .checkbox: return false
        default: return true
        }
    }
}

struct PropertySuggestion: Identifiable, Equatable {
    /// What is written when it is picked: a value, a tag, or `[[Note]]`.
    let value: String
    let label: String
    /// A note's folder, to tell two notes with one name apart.
    let detail: String?
    var id: String { value }
}

/// Which suggestions a row offers, from its type and how the vault fills it — never its key's name.
enum PropertySuggester {
    enum Source: Equatable {
        case none
        case notes(query: String)
        case values(query: String)
        case tags(query: String)
    }

    /// The unclosed `[[` being typed, if any: the text after it is a note query.
    static func openLink(in input: String) -> Range<String.Index>? {
        guard let open = input.range(of: "[[", options: .backwards) else { return nil }
        let after = input[open.upperBound...]
        return after.contains("]]") ? nil : open
    }

    static func source(for row: PropertyRowData, input: String) -> Source {
        if row.type == .aliases { return .none }
        switch row.editor {
        case .text, .list: break
        default: return .none
        }
        if let open = openLink(in: input) { return .notes(query: String(input[open.upperBound...])) }
        if row.type == .tags { return .tags(query: input) }
        let typing = !input.trimmingCharacters(in: .whitespaces).isEmpty
        if row.profile.mostlyLinks, typing { return .notes(query: input) }
        if row.profile.isVocabulary || typing { return .values(query: input) }
        return .none
    }

    static func suggestions(
        for row: PropertyRowData, input: String, excluding: [String], catalog: VaultCatalog
    ) -> [PropertySuggestion] {
        switch source(for: row, input: input) {
        case .none:
            return []
        case .notes(let query):
            return catalog.suggestNotes(query, limit: 6).map { note in
                let folder = (note.path as NSString).deletingLastPathComponent
                return PropertySuggestion(
                    value: PropertyLink.value(for: catalog.linkTarget(for: note)), label: note.name,
                    detail: folder.isEmpty ? nil : folder)
            }.filter { !excluding.contains($0.value) }
        case .values(let query):
            return catalog.suggestValues(for: row.key, query: query, excluding: excluding, limit: 6)
                .map { PropertySuggestion(value: $0, label: PropertyLink($0)?.displayName ?? $0, detail: nil) }
        case .tags(let query):
            return catalog.suggestTags(query, excluding: excluding, limit: 6)
                .map { PropertySuggestion(value: $0, label: $0, detail: nil) }
        }
    }

    /// The text field's value after picking: a link replaces the `[[` being typed, anything else
    /// replaces the whole input.
    static func apply(_ suggestion: PropertySuggestion, to input: String) -> String {
        if PropertyLink(suggestion.value) != nil, let open = openLink(in: input) {
            return String(input[..<open.lowerBound]) + suggestion.value
        }
        return suggestion.value
    }
}

/// Keyboard focus in the panel; the values themselves are always read from the note's YAML.
@MainActor
@Observable
final class PropertiesPanelModel {
    struct FocusRequest: Equatable {
        let key: String
        let token: Int
    }

    private(set) var focusRequest: FocusRequest?
    private var token = 0

    func requestFocus(_ key: String) {
        token += 1
        focusRequest = FocusRequest(key: key, token: token)
    }

    func token(for key: String) -> Int? {
        focusRequest?.key == key ? focusRequest?.token : nil
    }
}

// MARK: - Panel

/// The note's Properties, filled in above the text: one compact row per property the template made.
struct PropertiesPanel: View {
    @Environment(NotesCoordinator.self) private var notes
    let rows: [PropertyRowData]
    let noteID: NoteID?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                PropertyRow(row: row, noteID: noteID)
            }
        }
        .padding(.vertical, Theme.Spacing.xs)
        .padding(.horizontal, Theme.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Theme.Colors.cardFill))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .stroke(Theme.Colors.cardStroke, lineWidth: Theme.Size.hairline))
        .padding(.horizontal, Theme.Size.noteEditorInset - Theme.Spacing.md)
        .padding(.bottom, Theme.Spacing.xs)
        .onAppear { VaultContext.shared.refreshCatalogIfStale() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Properties")
    }
}

private enum PropertyMetrics {
    static let rowHeight: CGFloat = 26
    static let keyWidth: CGFloat = 104
    static let icon: CGFloat = 12
    static var valueFont: NSFont { NSFont.preferredFont(forTextStyle: .callout) }
    static let maxSuggestions = 6
}

private struct PropertyRow: View {
    @Environment(NotesCoordinator.self) private var notes
    let row: PropertyRowData
    let noteID: NoteID?

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.sm) {
            SymbolImage(name: row.type.symbol, size: PropertyMetrics.icon)
                .foregroundStyle(Theme.Colors.textTertiary)
                .frame(width: PropertyMetrics.icon + Theme.Spacing.xs, height: PropertyMetrics.rowHeight)
                .help(row.type.title)
                .accessibilityLabel(row.type.title)
            Text(row.key)
                .font(Theme.Typography.chip)
                .foregroundStyle(Theme.Colors.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: PropertyMetrics.keyWidth, height: PropertyMetrics.rowHeight, alignment: .leading)
                .help(row.key)
            value
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var value: some View {
        switch row.editor {
        case .raw:
            RawValue(row: row)
        case .checkbox:
            CheckboxValue(row: row, noteID: noteID)
        case .list:
            ListValue(row: row, noteID: noteID)
        case .text, .number, .date:
            TextValue(row: row, noteID: noteID)
        }
    }
}

// MARK: - Values

/// A single value: text, a number, or a date with a picker beside it.
private struct TextValue: View {
    @Environment(NotesCoordinator.self) private var notes
    let row: PropertyRowData
    let noteID: NoteID?

    @State private var draft = ""
    @State private var isFocused = false
    /// Until something is typed, the value on show is not a query: the whole vocabulary is offered.
    @State private var hasTyped = false
    @State private var suggestions: [PropertySuggestion] = []
    @State private var highlighted: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.Spacing.xs) {
                if !isFocused, let link = PropertyLink(draft) {
                    LinkChip(link: link, onRemove: nil)
                    tapToEdit
                } else {
                    PropertyInput(
                        text: $draft, placeholder: "Empty", focusToken: notes.propertiesPanel.token(for: row.key),
                        onCommand: handle, onFocusChange: focusChanged)
                        .frame(height: PropertyMetrics.rowHeight)
                }
                if !isFocused, let url = webURL {
                    Button { NSWorkspace.shared.open(url) } label: {
                        SymbolImage(name: "arrow.up.right.square", size: PropertyMetrics.icon)
                            .foregroundStyle(Theme.Colors.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .help("Open \(url.absoluteString)")
                }
                if case .date(let withTime) = row.editor {
                    DateValuePicker(text: draft, withTime: withTime) { commit($0) }
                }
            }
            SuggestionList(suggestions: suggestions, highlighted: highlighted, pick: pick)
        }
        .onAppear { draft = row.text }
        .onChange(of: row.text) { _, text in if !isFocused { draft = text } }
        .onChange(of: draft) { _, text in
            guard isFocused else { return }
            if row.editor == .number {
                let filtered = text.filter { "-0123456789.".contains($0) }
                if filtered != text { draft = filtered; return }
            }
            if text != row.text { hasTyped = true }
            refreshSuggestions()
        }
    }

    private var webURL: URL? {
        guard let url = URL(string: draft.trimmingCharacters(in: .whitespaces)),
            let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https"
        else { return nil }
        return url
    }

    private var tapToEdit: some View {
        Color.clear
            .frame(maxWidth: .infinity, minHeight: PropertyMetrics.rowHeight)
            .contentShape(Rectangle())
            .onTapGesture { notes.propertiesPanel.requestFocus(row.key) }
    }

    private func focusChanged(_ focused: Bool) {
        isFocused = focused
        hasTyped = false
        if focused {
            refreshSuggestions()
        } else {
            suggestions = []
            highlighted = nil
            commit(draft)
        }
    }

    private func refreshSuggestions() {
        let query = hasTyped ? draft : ""
        suggestions = PropertySuggester.suggestions(
            for: row, input: query, excluding: hasTyped ? [] : [draft], catalog: VaultContext.shared.catalog)
        // A link or a fixed vocabulary is picked; free text is typed, so Return keeps it.
        let picks = PropertySuggester.openLink(in: query) != nil || row.profile.mostlyLinks || query.isEmpty
        highlighted = suggestions.isEmpty ? nil : (picks ? 0 : nil)
    }

    private func commit(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        draft = trimmed
        notes.setProperty(row.key, to: trimmed.isEmpty ? .empty : .text(trimmed), noteID: noteID)
    }

    private func pick(_ suggestion: PropertySuggestion) {
        draft = PropertySuggester.apply(suggestion, to: draft)
        suggestions = []
        highlighted = nil
        commit(draft)
    }

    private func handle(_ command: PropertyInputCommand) -> Bool {
        switch command {
        case .up, .down:
            return moveHighlight(command == .down, suggestions: suggestions, highlighted: &highlighted)
        case .enter:
            if let index = highlighted, suggestions.indices.contains(index) {
                pick(suggestions[index])
            } else {
                suggestions = []
                commit(draft)
            }
            return true
        case .escape:
            if !suggestions.isEmpty {
                suggestions = []
                highlighted = nil
            } else {
                notes.focusEditorBody()
            }
            return true
        case .tab(let forward):
            notes.focusNextProperty(after: row.key, forward: forward)
            return true
        case .deleteOnEmpty:
            return false
        case .toggleFocus:
            notes.focusEditorBody()
            return true
        }
    }
}

/// Chips with ✕ and an input after them; Return or a comma adds one, ⌫ on an empty input takes one off.
private struct ListValue: View {
    @Environment(NotesCoordinator.self) private var notes
    let row: PropertyRowData
    let noteID: NoteID?

    @State private var input = ""
    @State private var isFocused = false
    @State private var suggestions: [PropertySuggestion] = []
    @State private var highlighted: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FlowLayout(spacing: Theme.Spacing.xs, lineSpacing: Theme.Spacing.xxs) {
                ForEach(Array(row.items.enumerated()), id: \.offset) { index, item in
                    chip(item, at: index)
                }
                PropertyInput(
                    text: $input, placeholder: row.items.isEmpty ? "Empty" : "",
                    focusToken: notes.propertiesPanel.token(for: row.key),
                    onCommand: handle, onFocusChange: focusChanged)
                    .frame(minWidth: 60, idealWidth: 120, maxWidth: .infinity)
                    .frame(height: PropertyMetrics.rowHeight)
            }
            .frame(minHeight: PropertyMetrics.rowHeight)
            SuggestionList(suggestions: suggestions, highlighted: highlighted, pick: pick)
        }
        .onChange(of: input) { _, text in
            guard text.contains(","), PropertySuggester.openLink(in: text) == nil else {
                refreshSuggestions()
                return
            }
            var parts = text.components(separatedBy: ",")
            let rest = parts.removeLast()
            add(parts)
            input = rest.trimmingCharacters(in: .whitespaces)
        }
    }

    @ViewBuilder
    private func chip(_ item: String, at index: Int) -> some View {
        if let link = PropertyLink(item) {
            LinkChip(link: link) { remove(at: index) }
        } else {
            PlainChip(label: row.type == .tags ? PropertyTag.normalized(item) : item) { remove(at: index) }
        }
    }

    private func focusChanged(_ focused: Bool) {
        isFocused = focused
        if focused {
            refreshSuggestions()
        } else {
            suggestions = []
            highlighted = nil
            if !input.trimmingCharacters(in: .whitespaces).isEmpty { add([input]) }
            input = ""
        }
    }

    private func refreshSuggestions() {
        guard isFocused else { return }
        suggestions = PropertySuggester.suggestions(
            for: row, input: input, excluding: row.items, catalog: VaultContext.shared.catalog)
        let picks = PropertySuggester.openLink(in: input) != nil || row.profile.mostlyLinks || input.isEmpty
        highlighted = suggestions.isEmpty ? nil : (picks ? 0 : nil)
    }

    private func normalized(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        let value = row.type == .tags ? PropertyTag.normalized(trimmed) : trimmed
        return value.isEmpty ? nil : value
    }

    private func add(_ raw: [String]) {
        var items = row.items
        for value in raw.compactMap(normalized) where !items.contains(value) { items.append(value) }
        guard items != row.items else { return }
        notes.setProperty(row.key, to: .list(items), noteID: noteID)
    }

    private func remove(at index: Int) {
        var items = row.items
        guard items.indices.contains(index) else { return }
        items.remove(at: index)
        notes.setProperty(row.key, to: items.isEmpty ? .empty : .list(items), noteID: noteID)
    }

    private func pick(_ suggestion: PropertySuggestion) {
        add([suggestion.value])
        input = ""
        refreshSuggestions()
    }

    private func handle(_ command: PropertyInputCommand) -> Bool {
        switch command {
        case .up, .down:
            return moveHighlight(command == .down, suggestions: suggestions, highlighted: &highlighted)
        case .enter:
            if let index = highlighted, suggestions.indices.contains(index) {
                pick(suggestions[index])
            } else if !input.trimmingCharacters(in: .whitespaces).isEmpty {
                add([input])
                input = ""
            }
            return true
        case .escape:
            if !suggestions.isEmpty {
                suggestions = []
                highlighted = nil
            } else {
                notes.focusEditorBody()
            }
            return true
        case .tab(let forward):
            notes.focusNextProperty(after: row.key, forward: forward)
            return true
        case .deleteOnEmpty:
            guard !row.items.isEmpty else { return false }
            remove(at: row.items.count - 1)
            return true
        case .toggleFocus:
            notes.focusEditorBody()
            return true
        }
    }
}

private struct CheckboxValue: View {
    @Environment(NotesCoordinator.self) private var notes
    let row: PropertyRowData
    let noteID: NoteID?

    var body: some View {
        Toggle(
            "",
            isOn: Binding(
                get: { row.value == .bool(true) },
                set: { notes.setProperty(row.key, to: .bool($0), noteID: noteID) })
        )
        .toggleStyle(.checkbox)
        .labelsHidden()
        .frame(height: PropertyMetrics.rowHeight)
    }
}

/// YAML Noot does not edit — a nested map, a `|` block — shown as written, to change in Obsidian.
private struct RawValue: View {
    let row: PropertyRowData

    var body: some View {
        Text(rawValue)
            .font(Theme.Typography.code)
            .foregroundStyle(Theme.Colors.textTertiary)
            .lineLimit(3)
            .truncationMode(.tail)
            .frame(minHeight: PropertyMetrics.rowHeight, alignment: .leading)
            .help("Edit this property in Obsidian  ⌥⌘O")
    }

    /// The lines after `key:`, without their indent.
    private var rawValue: String {
        var lines = row.rawYAML.components(separatedBy: "\n")
        guard !lines.isEmpty else { return "" }
        let first = lines.removeFirst()
        let inline = first.firstIndex(of: ":").map { first[first.index(after: $0)...] }?
            .trimmingCharacters(in: .whitespaces) ?? ""
        let rest = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return ([inline].filter { !$0.isEmpty } + rest).joined(separator: "\n")
    }
}

/// A compact picker beside the date's text, writing `YYYY-MM-DD` or `YYYY-MM-DDTHH:mm`.
private struct DateValuePicker: View {
    let text: String
    let withTime: Bool
    let commit: (String) -> Void

    private var format: String { withTime ? "yyyy-MM-dd'T'HH:mm" : "yyyy-MM-dd" }

    private func formatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }

    private var date: Date? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let formatter = formatter()
        if let date = formatter.date(from: trimmed) { return date }
        formatter.dateFormat = withTime ? "yyyy-MM-dd'T'HH:mm:ss" : "yyyy-MM-dd"
        return formatter.date(from: String(trimmed.prefix(withTime ? 19 : 10)))
    }

    var body: some View {
        if let date {
            DatePicker(
                "",
                selection: Binding(get: { date }, set: { commit(formatter().string(from: $0)) }),
                displayedComponents: withTime ? [.date, .hourAndMinute] : [.date]
            )
            .datePickerStyle(.compact)
            .labelsHidden()
            .controlSize(.small)
        } else {
            Button { commit(formatter().string(from: Date())) } label: {
                SymbolImage(name: "calendar.badge.plus", size: PropertyMetrics.icon)
                    .foregroundStyle(Theme.Colors.textTertiary)
            }
            .buttonStyle(.plain)
            .help(withTime ? "Set to now" : "Set to today")
        }
    }
}

// MARK: - Chips and suggestions

/// A `[[link]]`: its alias or name; a click opens it in Obsidian. Dimmed when no note has that name.
private struct LinkChip: View {
    let link: PropertyLink
    let onRemove: (() -> Void)?

    var body: some View {
        let resolved = VaultContext.shared.catalog.note(for: link) != nil
        ChipShape(onRemove: onRemove) {
            Button {
                if let url = VaultContext.shared.obsidianURL(forLink: link.target) { NSWorkspace.shared.open(url) }
            } label: {
                Text(link.displayName)
                    .foregroundStyle(Color(nsColor: .linkColor))
                    .opacity(resolved ? 1 : 0.5)
            }
            .buttonStyle(.plain)
            .help(resolved ? "Open \(link.target) in Obsidian" : "\(link.target) — no note with this name yet")
        }
    }
}

private struct PlainChip: View {
    let label: String
    let onRemove: () -> Void

    var body: some View {
        ChipShape(onRemove: onRemove) {
            Text(label).foregroundStyle(Theme.Colors.noteText)
        }
    }
}

private struct ChipShape<Label: View>: View {
    let onRemove: (() -> Void)?
    @ViewBuilder let label: Label

    var body: some View {
        HStack(spacing: Theme.Spacing.xxs) {
            label
                .font(Theme.Typography.chip)
                .lineLimit(1)
            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(Theme.Colors.textTertiary)
                        .frame(width: 12, height: 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove")
            }
        }
        .padding(.leading, Theme.Spacing.sm)
        .padding(.trailing, onRemove == nil ? Theme.Spacing.sm : Theme.Spacing.xs)
        .frame(height: PropertyMetrics.rowHeight - Theme.Spacing.sm)
        .background(Capsule().fill(Theme.Colors.controlSurface))
        .padding(.vertical, Theme.Spacing.xs - 1)
    }
}

private struct SuggestionList: View {
    let suggestions: [PropertySuggestion]
    let highlighted: Int?
    let pick: (PropertySuggestion) -> Void

    var body: some View {
        if !suggestions.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(suggestions.prefix(PropertyMetrics.maxSuggestions).enumerated()), id: \.element.id) {
                    index, suggestion in
                    Button { pick(suggestion) } label: {
                        HStack(spacing: Theme.Spacing.sm) {
                            Text(suggestion.label)
                                .foregroundStyle(Theme.Colors.noteText)
                                .lineLimit(1)
                            if let detail = suggestion.detail {
                                Text(detail)
                                    .foregroundStyle(Theme.Colors.textTertiary)
                                    .lineLimit(1)
                                    .truncationMode(.head)
                            }
                            Spacer(minLength: 0)
                        }
                        .font(Theme.Typography.chip)
                        .padding(.horizontal, Theme.Spacing.sm)
                        .frame(height: PropertyMetrics.rowHeight - 4)
                        .contentShape(Rectangle())
                        .background(
                            RoundedRectangle(cornerRadius: Theme.Radius.menu, style: .continuous)
                                .fill(index == highlighted ? Theme.Colors.selection : .clear))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(Theme.Spacing.xxs)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.barControl, style: .continuous)
                    .fill(Theme.Colors.controlSurface))
            .padding(.bottom, Theme.Spacing.xs)
        }
    }
}

/// ↑ / ↓ through the suggestions; false when there are none, so the field moves its caret.
private func moveHighlight(_ down: Bool, suggestions: [PropertySuggestion], highlighted: inout Int?) -> Bool {
    let count = min(suggestions.count, PropertyMetrics.maxSuggestions)
    guard count > 0 else { return false }
    if let index = highlighted {
        highlighted = (index + (down ? 1 : -1) + count) % count
    } else {
        highlighted = down ? 0 : count - 1
    }
    return true
}

/// Chips that wrap onto the next line, with the input taking what is left of the last one.
private struct FlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(subviews, width: width)
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for item in row.items {
                subviews[item.index].place(
                    at: CGPoint(x: x, y: y + (row.height - item.size.height) / 2),
                    proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var items: [(index: Int, size: CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    /// The last subview (the input) stretches to the end of its line.
    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows = [Row()]
        for index in subviews.indices {
            let isLast = index == subviews.count - 1
            var size = subviews[index].sizeThatFits(.unspecified)
            let used = rows[rows.count - 1].width + (rows[rows.count - 1].items.isEmpty ? 0 : spacing)
            let minimum = isLast ? subviews[index].sizeThatFits(ProposedViewSize(width: 0, height: nil)).width : size.width
            if !rows[rows.count - 1].items.isEmpty, used + minimum > width {
                rows.append(Row())
            }
            let start = rows[rows.count - 1].width + (rows[rows.count - 1].items.isEmpty ? 0 : spacing)
            if isLast, width.isFinite {
                size.width = max(minimum, width - start)
                size.height = subviews[index].sizeThatFits(ProposedViewSize(width: size.width, height: nil)).height
            }
            rows[rows.count - 1].items.append((index, size))
            rows[rows.count - 1].width = start + size.width
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}

// MARK: - Input

enum PropertyInputCommand: Equatable {
    case up, down, enter, escape, deleteOnEmpty, toggleFocus
    case tab(forward: Bool)
}

/// A borderless one-line field that reports the panel's keys instead of handling them itself.
private struct PropertyInput: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    /// A new token asks the field to take keyboard focus.
    let focusToken: Int?
    let onCommand: (PropertyInputCommand) -> Bool
    let onFocusChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> PropertyInputField {
        let field = PropertyInputField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.font = PropertyMetrics.valueFont
        field.textColor = NSColor(Theme.Colors.noteText)
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        update(field, context: context)
        return field
    }

    func updateNSView(_ field: PropertyInputField, context: Context) {
        context.coordinator.parent = self
        update(field, context: context)
    }

    private func update(_ field: PropertyInputField, context: Context) {
        if field.stringValue != text { field.stringValue = text }
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [.font: PropertyMetrics.valueFont, .foregroundColor: NSColor(Theme.Colors.textTertiary)])
        field.onFocus = { [weak coordinator = context.coordinator] in coordinator?.parent.onFocusChange($0) }
        field.onToggleFocus = { [weak coordinator = context.coordinator] in _ = coordinator?.parent.onCommand(.toggleFocus) }
        if let token = focusToken, token != context.coordinator.focusedToken {
            context.coordinator.focusedToken = token
            DispatchQueue.main.async { [weak field] in
                guard let field, let window = field.window else { return }
                window.makeFirstResponder(field)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PropertyInput
        var focusedToken: Int?

        init(parent: PropertyInput) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveUp(_:)): return parent.onCommand(.up)
            case #selector(NSResponder.moveDown(_:)): return parent.onCommand(.down)
            case #selector(NSResponder.insertNewline(_:)): return parent.onCommand(.enter)
            case #selector(NSResponder.cancelOperation(_:)): return parent.onCommand(.escape)
            case #selector(NSResponder.insertTab(_:)): return parent.onCommand(.tab(forward: true))
            case #selector(NSResponder.insertBacktab(_:)): return parent.onCommand(.tab(forward: false))
            case #selector(NSResponder.deleteBackward(_:)):
                guard textView.string.isEmpty else { return false }
                return parent.onCommand(.deleteOnEmpty)
            default: return false
            }
        }
    }
}

final class PropertyInputField: NSTextField {
    var onFocus: ((Bool) -> Void)?
    var onToggleFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        onFocus?(true)
        return true
    }

    /// Sent when the field editor lets go, edited or not, so an untouched field still closes.
    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        onFocus?(false)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if currentEditor() != nil, modifiers == .command, event.charactersIgnoringModifiers == ";" {
            if !event.isARepeat { onToggleFocus?() }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
