import AppKit
import SwiftUI

struct WindowDragArea: NSViewRepresentable {
    var label = "Перетащить панель ответов"
    func makeNSView(context: Context) -> HeaderDragView {
        let view = HeaderDragView()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.setAccessibilityLabel(label)
        view.toolTip = "Потяните шапку, чтобы передвинуть окно"
        return view
    }

    func updateNSView(_ view: HeaderDragView, context: Context) { view.setAccessibilityLabel(label) }
}

final class HeaderDragView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        NSCursor.closedHand.push()
        defer { NSCursor.pop() }
        window?.performDrag(with: event)
    }
}
