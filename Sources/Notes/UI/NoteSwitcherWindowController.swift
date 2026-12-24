import AppKit
import SwiftUI

/// The note picker's and the folder picker's window: a child of the note panel, so it tracks its host's every move and can still outgrow it.
@MainActor
final class NoteSwitcherWindowController: NSObject, NSWindowDelegate {
    private let chords: [String: () -> Void]
    private let isPresented: () -> Bool
    /// Takes whether the editor gets the keyboard back.
    private let dismiss: (Bool) -> Void
    private let content: (_ onContentHeight: @escaping (CGFloat) -> Void) -> AnyView
    private var panel: NotesPanel?
    private var height = Theme.Size.noteSwitcher.height

    init(
        chords: [String: () -> Void], isPresented: @escaping () -> Bool, dismiss: @escaping (Bool) -> Void,
        content: @escaping (_ onContentHeight: @escaping (CGFloat) -> Void) -> some View
    ) {
        self.chords = chords
        self.isPresented = isPresented
        self.dismiss = dismiss
        self.content = { AnyView(content($0)) }
    }

    func show(under host: NSWindow) {
        let panel = ensurePanel()
        anchor(panel, under: host)
        if panel.parent !== host {
            panel.parent?.removeChildWindow(panel)
            host.addChildWindow(panel, ordered: .above)
        }
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
    }

    func hide() {
        guard let panel else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    // MARK: - NSWindowDelegate

    /// Closes like a popover; focus stays where the click landed.
    func windowDidResignKey(_ notification: Notification) {
        guard isPresented() else { return }
        dismiss(false)
    }

    // MARK: - Private

    private func ensurePanel() -> NotesPanel {
        if let panel { return panel }
        let root = content { [weak self] in self?.resize(toContentHeight: $0) }
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        let panel = NotesPanel(
            content: hosting,
            size: Theme.Size.noteSwitcher,
            styleMask: .borderless,
            acceptsMain: false)
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.dismiss(true) }
        panel.commandChords = chords
        self.panel = panel
        return panel
    }

    private func anchor(_ panel: NotesPanel, under host: NSWindow) {
        let size = CGSize(width: Theme.Size.noteSwitcher.width, height: height)
        let host = host.frame
        let origin = CGPoint(
            x: host.midX - size.width / 2,
            y: host.maxY - Theme.Size.noteTitlebar - Theme.Size.noteSwitcherDrop - size.height)
        panel.setFrame(NSRect(origin: origin, size: size), display: false)
    }

    private func resize(toContentHeight content: CGFloat) {
        let fitted = min(Theme.Size.noteSwitcher.height, Theme.Size.noteSearchHeight + content)
        guard abs(fitted - height) > 0.5 else { return }
        height = fitted
        guard let panel, let host = panel.parent else { return }
        anchor(panel, under: host)
        panel.invalidateShadow()
    }
}
