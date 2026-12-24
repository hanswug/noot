import SwiftUI

/// The note picker's twin for folders: every folder in the vault in one searchable list.
/// Return shows a folder and makes new notes there; ⌘Return files the open note into it.
struct FolderPickerView: View {
    let onContentHeight: (CGFloat) -> Void
    @Environment(NotesCoordinator.self) private var notes
    @FocusState private var searchFocused: Bool

    private static let footerHeight: CGFloat = 26

    private var surface: RoundedRectangle {
        RoundedRectangle(cornerRadius: Theme.Radius.menuPanel, style: .continuous)
    }

    var body: some View {
        VStack(spacing: 0) {
            searchField
            results
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .frosted(in: surface)
        .clipShape(surface)
        .onAppear(perform: focusSearch)
        .onChange(of: notes.folderFocusRevision) { _, _ in focusSearch() }
        .onKeyPress(.downArrow) {
            notes.moveFolderSelection(by: 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            notes.moveFolderSelection(by: -1)
            return .handled
        }
        .onKeyPress(keys: [.return, KeyEquivalent("\u{3}")]) { _ in
            if let folder = notes.folderSelection { notes.showFolder(folder) }
            return .handled
        }
    }

    private var searchField: some View {
        @Bindable var notes = notes
        return HStack(spacing: Theme.Spacing.md) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.Colors.textSecondary)
            TextField("Search folders…", text: $notes.folderQuery)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onExitCommand { notes.closeFolderPicker() }
                .accessibilityLabel("Search Folders")
        }
        .padding(.horizontal, Theme.Spacing.xl)
        .frame(height: Theme.Size.noteSearchHeight)
    }

    @ViewBuilder
    private var results: some View {
        let folders = notes.visibleFolders
        if folders.isEmpty {
            Text("No folders found")
                .foregroundStyle(Theme.Colors.textSecondary)
                .frame(maxWidth: .infinity)
                .frame(height: Theme.Size.noteSwitcherEmptyHeight)
                .measuredHeight { onContentHeight($0 + Self.footerHeight) }
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(folders, id: \.self) { path in
                            FolderPickerRow(
                                name: notes.folderName(path),
                                parent: (path as NSString).deletingLastPathComponent,
                                isCurrent: path == notes.currentFolder,
                                selected: path == notes.folderSelection,
                                onShow: { notes.showFolder(path) },
                                onMove: { notes.moveNote(to: path) })
                        }
                    }
                    .padding(Theme.Spacing.md)
                    .measuredHeight { onContentHeight($0 + Self.footerHeight) }
                }
                .onChange(of: notes.folderSelection) { _, selected in
                    if let selected { proxy.scrollTo(selected, anchor: .center) }
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Text("⏎ Show folder")
            Spacer()
            Text("⌘⏎ Move this note")
        }
        .font(Theme.Typography.keyCap)
        .foregroundStyle(Theme.Colors.textTertiary)
        .padding(.horizontal, Theme.Spacing.xl)
        .frame(height: Self.footerHeight)
    }

    private func focusSearch() {
        Task { @MainActor in
            await Task.yield()
            searchFocused = true
        }
    }
}

private struct FolderPickerRow: View {
    let name: String
    let parent: String
    let isCurrent: Bool
    let selected: Bool
    let onShow: () -> Void
    let onMove: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: Theme.Spacing.lg) {
            SymbolImage(name: isCurrent ? "folder.fill" : "folder", size: Theme.Size.noteGlyph)
                .foregroundStyle(Theme.Colors.textSecondary)
                .frame(width: Theme.Size.rowIcon, height: Theme.Size.rowIcon)
            Text(name)
                .font(Theme.Typography.rowTitle)
                .lineLimit(1)
                .layoutPriority(1)
            if !parent.isEmpty {
                Text(parent)
                    .font(Theme.Typography.rowTrailing)
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 0)
            if !isCurrent, selected || hovered {
                Button(action: onMove) {
                    Image(systemName: "arrow.right.doc.on.clipboard")
                        .frame(width: Theme.Size.noteGlyph, height: Theme.Size.noteGlyph)
                }
                .buttonStyle(.plain)
                .help("Move this note to \(name)")
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                .fill(selected ? Theme.Colors.selection : hovered ? Theme.Colors.rowHover : .clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: onShow)
        .onHover { hovered = $0 }
        .help(isCurrent ? "Showing this folder" : "Show this folder")
        .accessibilityElement(children: .combine)
        .accessibilityLabel(parent.isEmpty ? name : "\(name), in \(parent)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(.default, onShow)
        .accessibilityAction(named: "Move this note here", onMove)
    }
}
