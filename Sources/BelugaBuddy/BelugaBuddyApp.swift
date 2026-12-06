import AppKit
import SwiftUI

@main
struct BelugaBuddyEntry {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = BelugaAppDelegate()
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class BelugaAppDelegate: NSObject, NSApplicationDelegate {
    private let engine = BelugaIdleEngine()
    private let bubbles = BubbleController()

    private var panel: FloatingBelugaPanel?
    private var statusItem: NSStatusItem?

    private var currentSize: BelugaSizePreset = .medium
    private var alwaysOnTop: Bool = true
    private var showDebugPill: Bool = false {
        didSet { rebuildRootView() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusBar()
        setupFloatingPanel()
        engine.start()
    }

    private func setupFloatingPanel() {
        let size = currentSize.windowSize
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        // Gently nestle in the lower-right calm corner of the desktop
        let origin = NSPoint(
            x: screenFrame.maxX - size.width - 48,
            y: screenFrame.minY + 48
        )
        let panel = FloatingBelugaPanel(contentRect: NSRect(origin: origin, size: size))
        panel.contextMenuProvider = { [weak self] in
            self?.buildMenu() ?? NSMenu()
        }
        panel.onDoubleClick = { [weak self] in
            self?.bubbles.spawnBubbleCluster(count: 2)
        }

        self.panel = panel
        rebuildRootView()
        panel.orderFrontRegardless()
    }

    private func rebuildRootView() {
        guard let panel else { return }
        let binding = Binding<Bool>(
            get: { [weak self] in self?.showDebugPill ?? false },
            set: { [weak self] val in self?.showDebugPill = val }
        )
        let root = BelugaStageView(engine: engine, bubbles: bubbles, showDebugPill: binding)
        let hosting = NSHostingView(rootView: root)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.layer?.isOpaque = false
        panel.contentView = hosting
    }

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "water.waves", accessibilityDescription: "Beluga Buddy")
            button.toolTip = "Beluga Buddy"
        }
        item.menu = buildMenu()
        self.statusItem = item
    }

    private func refreshMenus() {
        statusItem?.menu = buildMenu()
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()

        let header = NSMenuItem(title: "Beluga Buddy (Prototype)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let bubbleItem = NSMenuItem(title: "Blow Bubbles", action: #selector(handleBlowBubbles), keyEquivalent: "b")
        bubbleItem.target = self
        menu.addItem(bubbleItem)

        let eyesItem = NSMenuItem(title: "Play \"Eyes Closed\" Quirk", action: #selector(handlePlayEyesClosed), keyEquivalent: "e")
        eyesItem.target = self
        menu.addItem(eyesItem)

        let swishItem = NSMenuItem(title: "Play \"Tail Swish\"", action: #selector(handlePlayTailSwish), keyEquivalent: "t")
        swishItem.target = self
        menu.addItem(swishItem)

        menu.addItem(.separator())

        // Size submenu
        let sizeMenu = NSMenu()
        for preset in BelugaSizePreset.allCases {
            let item = NSMenuItem(title: preset.rawValue, action: #selector(handleSelectSize(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = preset.rawValue
            item.state = (preset == currentSize) ? .on : .off
            sizeMenu.addItem(item)
        }
        let sizeRoot = NSMenuItem(title: "Size", action: nil, keyEquivalent: "")
        sizeRoot.submenu = sizeMenu
        menu.addItem(sizeRoot)

        let pinItem = NSMenuItem(title: "Always on Top", action: #selector(handleToggleAlwaysOnTop), keyEquivalent: "")
        pinItem.target = self
        pinItem.state = alwaysOnTop ? .on : .off
        menu.addItem(pinItem)

        let debugItem = NSMenuItem(title: "Show Active Clip Label", action: #selector(handleToggleDebugPill), keyEquivalent: "d")
        debugItem.target = self
        debugItem.state = showDebugPill ? .on : .off
        menu.addItem(debugItem)

        let visible = panel?.isVisible ?? false
        let toggleVis = NSMenuItem(
            title: visible ? "Hide Beluga" : "Show Beluga",
            action: #selector(handleToggleVisibility),
            keyEquivalent: ""
        )
        toggleVis.target = self
        menu.addItem(toggleVis)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Beluga Buddy", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    @objc private func handleBlowBubbles() {
        bubbles.spawnBubbleCluster(count: 3)
    }

    @objc private func handlePlayEyesClosed() {
        engine.playClipNow(.eyesClosed)
    }

    @objc private func handlePlayTailSwish() {
        engine.playClipNow(.tailSwish)
    }

    @objc private func handleSelectSize(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let preset = BelugaSizePreset(rawValue: raw),
              let panel else { return }
        currentSize = preset
        let newSize = preset.windowSize
        let oldFrame = panel.frame
        // Keep center anchored when resizing
        let newOrigin = NSPoint(
            x: oldFrame.midX - newSize.width / 2,
            y: oldFrame.midY - newSize.height / 2
        )
        panel.setFrame(NSRect(origin: newOrigin, size: newSize), display: true, animate: true)
        refreshMenus()
    }

    @objc private func handleToggleAlwaysOnTop() {
        alwaysOnTop.toggle()
        panel?.level = alwaysOnTop ? .floating : .normal
        refreshMenus()
    }

    @objc private func handleToggleDebugPill() {
        showDebugPill.toggle()
        refreshMenus()
    }

    @objc private func handleToggleVisibility() {
        guard let panel else { return }
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
        }
        refreshMenus()
    }

    @objc private func handleQuit() {
        NSApp.terminate(nil)
    }
}
