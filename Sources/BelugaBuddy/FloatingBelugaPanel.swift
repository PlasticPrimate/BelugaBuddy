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
    var onDoubleClick: (() -> Void)?

    private var dragStartMouseScreen: NSPoint?
    private var dragStartWindowOrigin: NSPoint?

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
        // Use manual mouseDragged + setFrameOrigin instead of WindowServer's drag loop,
        // which forcibly clamps standard floating windows below the menu bar.
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // Allow free positioning via setFrameOrigin without macOS menu-bar clamp
        return frameRect
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            if event.clickCount == 2 {
                onDoubleClick?()
                dragStartMouseScreen = nil
                return
            }
            dragStartMouseScreen = NSEvent.mouseLocation
            dragStartWindowOrigin = frame.origin
            return

        case .leftMouseDragged:
            guard let startMouse = dragStartMouseScreen,
                  let startOrigin = dragStartWindowOrigin else {
                super.sendEvent(event)
                return
            }
            let cur = NSEvent.mouseLocation
            var newOrigin = NSPoint(
                x: startOrigin.x + (cur.x - startMouse.x),
                y: startOrigin.y + (cur.y - startMouse.y)
            )
            // Softly clamp so Beluga's visible body can glide right up to the top of the screen
            // (and never gets lost completely off-screen)
            if let screen = self.screen ?? NSScreen.main {
                let full = screen.frame
                let minY = full.minY - frame.height * 0.20
                let maxY = full.maxY - frame.height * 0.65
                let minX = full.minX - frame.width * 0.20
                let maxX = full.maxX - frame.width * 0.80
                newOrigin.y = min(max(newOrigin.y, minY), maxY)
                newOrigin.x = min(max(newOrigin.x, minX), maxX)
            }
            setFrameOrigin(newOrigin)
            return

        case .leftMouseUp:
            dragStartMouseScreen = nil
            dragStartWindowOrigin = nil
            return

        case .rightMouseDown:
            if let menu = contextMenuProvider?(), let view = contentView {
                NSMenu.popUpContextMenu(menu, with: event, for: view)
                return
            }

        default:
            break
        }
        super.sendEvent(event)
    }
}
