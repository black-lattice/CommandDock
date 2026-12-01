import AppKit
import SwiftUI
import CommandDockCore

final class LauncherPanel: NSPanel {
    private let canvas = NSView()
    private var naturalSize: NSSize = .zero
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    static func make(store: AppStore, delegate: NSWindowDelegate,
                     launch: @escaping (UInt16) -> Void, dismiss: @escaping () -> Void,
                     manageBindings: @escaping () -> Void, editBinding: @escaping (KeyboardKey) -> Void) -> LauncherPanel {
        let root = KeyboardView(store: store, launch: launch, dismiss: dismiss,
            manageBindings: manageBindings, editBinding: editBinding)
        let hosting = NSHostingView(rootView: root)
        let size = hosting.fittingSize
        let panel = LauncherPanel(contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.transient,.ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.delegate = delegate
        panel.naturalSize = size
        // Clip the material and hosting view together; backdrop layers can extend
        // beyond the visual effect view's own rounded layer.
        let canvas = panel.canvas
        canvas.frame = NSRect(origin: .zero, size: size)
        canvas.wantsLayer = true
        canvas.layer?.cornerRadius = 18; canvas.layer?.masksToBounds = true
        let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        background.material = .hudWindow; background.blendingMode = .behindWindow; background.state = .active
        background.maskImage = NSImage(size: size, flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 18, yRadius: 18).fill()
            return true
        }
        hosting.frame = canvas.bounds
        canvas.addSubview(background)
        canvas.addSubview(hosting)
        let content = NSView(frame: canvas.frame)
        content.addSubview(canvas)
        panel.contentView = content
        return panel
    }

    func place(in visibleFrame: NSRect) {
        let availableWidth = max(1, visibleFrame.width - 24)
        let availableHeight = max(1, visibleFrame.height - 24)
        let scale = min(1, availableWidth / naturalSize.width, availableHeight / naturalSize.height)
        let size = NSSize(width: naturalSize.width * scale, height: naturalSize.height * scale)
        let origin = NSPoint(x: visibleFrame.midX - size.width / 2, y: visibleFrame.midY - size.height / 2)
        setFrame(NSRect(origin: origin, size: size), display: false)
        // Keep native controls and hit testing in the keyboard's original coordinate space.
        canvas.frame = NSRect(origin: .zero, size: size)
        canvas.bounds = NSRect(origin: .zero, size: naturalSize)
    }
}
