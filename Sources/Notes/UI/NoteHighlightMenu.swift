import AppKit

/// The highlighter's colours. A menu never takes the keyboard from the editor, so the selection
/// it acts on is still there when a colour is picked.
@MainActor
enum NoteHighlightMenu {
    private final class Item: NSMenuItem {
        var pick: (() -> Void)?
        @objc func choose() { pick?() }
    }

    static func make(current: NoteHighlight?, pick: @escaping (NoteHighlight) -> Void) -> NSMenu {
        let menu = NSMenu(title: "Highlight")
        func add(_ title: String, image: NSImage?, color: NoteHighlight, checked: Bool = false) {
            let item = Item(title: title, action: #selector(Item.choose), keyEquivalent: "")
            item.target = item
            item.image = image
            item.state = checked ? .on : .off
            item.pick = { pick(color) }
            menu.addItem(item)
        }
        for color in NoteHighlight.allCases {
            add(color.title, image: swatch(color), color: color, checked: color == current)
        }
        if let current {
            menu.addItem(.separator())
            // Choosing the colour it already has is what takes a highlight off.
            add("Remove Highlight", image: nil, color: current)
        }
        return menu
    }

    static func show(current: NoteHighlight?, pick: @escaping (NoteHighlight) -> Void) {
        let menu = make(current: current, pick: pick)
        let mouse = NSEvent.mouseLocation
        menu.popUp(positioning: nil, at: NSPoint(x: mouse.x - 12, y: mouse.y + menu.size.height + 14), in: nil)
    }

    private static func swatch(_ color: NoteHighlight) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            if color == .plain {
                NSColor.secondaryLabelColor.setStroke()
                circle.stroke()
            } else {
                Theme.Colors.highlightSwatch(color).setFill()
                circle.fill()
            }
            return true
        }
    }
}
