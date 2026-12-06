import AppKit
import SwiftUI

enum BelugaSizePreset: String, CaseIterable {
    case small  = "Small"
    case medium = "Medium"
    case large  = "Large"

    var windowSize: NSSize {
        switch self {
        case .small:  return NSSize(width: 280, height: 245)
        case .medium: return NSSize(width: 360, height: 305)
        case .large:  return NSSize(width: 460, height: 378)
        }
    }
}

final class FloatingBelugaPanel: NSPanel {
    var contextMenuProvider: (() -> NSMenu)?

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = contextMenuProvider?(), let view = contentView {
            NSMenu.popUpContextMenu(menu, with: event, for: view)
        } else {
            super.rightMouseDown(with: event)
        }
    }
}
