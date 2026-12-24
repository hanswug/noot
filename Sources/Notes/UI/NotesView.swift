import SwiftUI

struct NotesView: View {
    @Environment(NotesCoordinator.self) private var notes

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Colors.panelScrim)
        .background(GlassEffectView())
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        // The band above is the title bar; AppKit must not inset the content a second time.
        .ignoresSafeArea()
        .onChange(of: notes.showsFormattingBar && notes.hasActiveNote) { _, shown in
            if !shown { notes.closeHeadingMenu() }
        }
    }

    /// The hosting view hides the real title bar, so this band drags the window itself.
    private var titleBar: some View {
        HStack(spacing: 0) {
            Color.clear
                .contentShape(Rectangle())
                .overlay { NoteTitlebarDragRegion(onDoubleClick: notes.moveToTopRight, onMenu: notes.showSettingsMenu) }
                // Between the traffic lights and the buttons, so neither ever covers it.
                .overlay { title.padding(.leading, Theme.Size.noteTrafficLightInset + 56) }
            NoteTitlebarActions()
        }
        .frame(height: Theme.Size.noteTitlebar)
    }

    private var title: some View {
        Text(notes.activeTitle)
            .font(Theme.Typography.noteTitle)
            .lineLimit(1)
            .truncationMode(.tail)
            .allowsHitTesting(false)
            .padding(.horizontal, Theme.Spacing.md)
    }

    @ViewBuilder
    private var content: some View {
        if notes.hasActiveNote {
            editorSurface
        } else {
            emptyState
        }
    }

    private var editorSurface: some View {
        VStack(spacing: 0) {
            if let rows = notes.propertyRows {
                PropertiesPanel(rows: rows, noteID: notes.editorInput?.id)
                    .id(notes.editorInput?.id)
            }
            if let input = notes.editorInput {
                NoteEditorView(
                    input: input,
                    rendersMarkdown: notes.rendersMarkdown,
                    onSourceChange: notes.updateSource,
                    onCharacterCountChange: notes.updateCharacterCount,
                    onFormattingChange: notes.updateFormatting,
                    onReady: notes.editorReady
                )
            }
            if notes.showsFormattingBar {
                formattingBand
            } else {
                footer
            }
        }
    }

    /// The count hides first, and the band keeps the offered width so the bar never widens a note.
    private var formattingBand: some View {
        HStack(spacing: Theme.Spacing.md) {
            ViewThatFits(in: .horizontal) {
                characterCount
                Color.clear.frame(width: 0, height: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            NoteFormattingBar()
                .fixedSize()
        }
        // Expanded, the bar needs the narrowest window's full width.
        .padding(.leading, notes.isFormattingBarExpanded ? 0 : Theme.Size.noteEditorInset)
        .padding(.trailing, Theme.Spacing.md)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
        .frame(height: Theme.Size.bottomBarHeight)
    }

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.lg) {
            SymbolImage(name: "text.page", size: Theme.Size.noteEmptyGlyph)
                .foregroundStyle(Theme.Colors.textTertiary)
            Text("No Notes")
                .font(Theme.Typography.rowTitle)
                .foregroundStyle(Theme.Colors.textSecondary)
            Button("Create Note") { notes.createNote() }
                .buttonStyle(.plain)
                .font(Theme.Typography.bar)
                .padding(.horizontal, Theme.Spacing.xl)
                .frame(height: Theme.Size.barButtonHeight)
                .frosted(in: Capsule())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        characterCount
            .frame(maxWidth: .infinity)
            .frame(height: Theme.Size.noteFooterHeight)
    }

    private var characterCount: some View {
        Text(notes.characterCountLabel)
            .font(Theme.Typography.rowTrailing)
            .foregroundStyle(Theme.Colors.textTertiary)
            .lineLimit(1)
            .accessibilityLabel("\(notes.characterCountLabel) in this note")
    }
}

private struct NoteTitlebarDragRegion: NSViewRepresentable {
    let onDoubleClick: () -> Void
    let onMenu: () -> Void

    func makeNSView(context: Context) -> NoteTitlebarDragView {
        let view = NoteTitlebarDragView()
        view.onDoubleClick = onDoubleClick
        view.onMenu = onMenu
        return view
    }
    func updateNSView(_ view: NoteTitlebarDragView, context: Context) {
        view.onDoubleClick = onDoubleClick
    }
}

private final class NoteTitlebarDragView: NSView {
    var onDoubleClick: (() -> Void)?
    var onMenu: (() -> Void)?

    override func rightMouseDown(with event: NSEvent) { onMenu?() }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            onMenu?()
            return
        }
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        window?.performDrag(with: event)
    }
}

/// The title bar's trailing controls: the launcher's footer capsule, with glyphs instead of pills.
private struct NoteTitlebarActions: View {
    @Environment(NotesCoordinator.self) private var notes

    var body: some View {
        HStack(spacing: Theme.Spacing.xxs) {
            action("plus", "Create Note", notes.createNoteHelp) { notes.createNote() }
                .contextMenu {
                    if notes.vault != nil {
                        Button("New Unique Note") { notes.createNote(.unique) }
                        Button("New Standard Note") { notes.createNote(.standard) }
                    }
                }
            action("rectangle.stack", "Browse Notes", "Browse Notes  ⌘P", notes.searchNotes)
            if notes.vault == nil {
                action("folder", "Open Notes Folder", "Open Notes Folder  ⌘O", notes.openNotesFolder)
            } else {
                action("folder", "Change Folder", "\(notes.folderLabel) — Change Folder  ⇧⌘P", notes.toggleFolderPicker)
                action("arrow.up.forward.app", "Open in Obsidian", "Open in Obsidian  ⌥⌘O", notes.openInObsidian)
            }
            action("gearshape", "Settings", "Settings  ⌘,", notes.showSettingsMenu)
        }
        .padding(Theme.Spacing.xs)
        .frosted(in: Capsule())
        .padding(.trailing, Theme.Spacing.md)
    }

    private func action(
        _ symbol: String,
        _ label: String,
        _ help: String,
        _ perform: @escaping () -> Void
    ) -> some View {
        BarButton(action: perform) {
            SymbolImage(name: symbol, size: Theme.Size.noteGlyph)
        }
        .accessibilityLabel(label)
        .help(help)
    }
}
