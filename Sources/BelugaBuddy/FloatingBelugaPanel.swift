import AppKit
import SwiftUI

enum BelugaSizePreset: String, CaseIterable {
    case small  = "Small"
    case medium = "Medium"
    case large  = "Large"

    var windowSize: NSSize {
        switch self {
        case .small:  return NSSize(width: 270, height: 215)
        case .medium: return NSSize(width: 350, height: 275)
        case .large:  return NSSize(width: 450, height: 348)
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

    /// Allow the transparent bubble headroom above Beluga's head to extend past the menu bar
    /// so Beluga itself can be dragged freely all the way to the top of the screen!
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        guard let screen = screen ?? self.screen ?? NSScreen.main else {
            return frameRect
        }
        var rect = frameRect
        let visible = screen.visibleFrame
        let full = screen.frame

        // Allow top transparent margin (~28% of panel height) to tuck smoothly above visibleFrame.maxY
        let topAllowance = rect.height * 0.28
        let maxOriginY = (visible.maxY + topAllowance) - rect.height
        let minOriginY = full.minY - rect.height * 0.15
        rect.origin.y = min(max(rect.origin.y, minOriginY), maxOriginY)

        // Allow slight horizontal tuck near screen edges while keeping Beluga always reachable
        let minOriginX = full.minX - rect.width * 0.15
        let maxOriginX = full.maxX - rect.width * 0.85
        rect.origin.x = min(max(rect.origin.x, minOriginX), maxOriginX)

        return rect
    }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = contextMenuProvider?(), let view = contentView {
            NSMenu.popUpContextMenu(menu, with: event, for: view)
        } else {
            super.rightMouseDown(with: event)
        }
    }
}
