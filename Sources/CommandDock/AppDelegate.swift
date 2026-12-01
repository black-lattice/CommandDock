import AppKit
import SwiftUI
import Combine
import ApplicationServices
import CommandDockCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let store = AppStore()
    private let listener = EventListener()
    private var statusItem: NSStatusItem!
    private let menuStatus = NSMenuItem()
    private let pauseItem = NSMenuItem()
    private var updater: AppUpdater?
    private var overlay: LauncherPanel?
    private var settingsWindow: NSWindow?
    private let settingsNavigation = SettingsNavigation()
    private var subscriptions: Set<AnyCancellable> = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var showingError = false
    private var previousApplication: NSRunningApplication?
    private var overlayApplication: NSRunningApplication?
    private var session = LauncherSession()
    private var presentation: DispatchWorkItem?
    private var sessionStartedAt: TimeInterval = 0
    private var measuringSession = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let identifier = Bundle.main.bundleIdentifier ?? "yunfenggroup.CommandDock"
        if NSRunningApplication.runningApplications(withBundleIdentifier: identifier).contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            NSApp.terminate(nil); return
        }
        setupApplicationMenu()
        setupMenu()
        listener.enabled = { [weak self] in
            guard let self = self else { return false }
            return !self.store.paused && self.store.autoPausedAppName == nil && self.settingsWindow?.isKeyWindow != true && self.settingsWindow?.attachedSheet == nil && !self.showingError
        }
        listener.triggerMode = { [weak self] in self?.store.triggerMode ?? .eitherCommand }
        listener.customHotKey = { [weak self] in self?.store.customHotKey ?? CustomHotKey() }
        store.$triggerMode.dropFirst().sink { [weak self] _ in
            self?.listener.resetGesture(); self?.hideOverlay()
        }.store(in: &subscriptions)
        store.$customHotKey.dropFirst().sink { [weak self] _ in
            self?.listener.resetGesture(); self?.hideOverlay()
        }.store(in: &subscriptions)
        listener.active = { [weak self] in self?.session.isActive == true }
        listener.reveal = { [weak self] in self?.schedulePresentation(delay: 0) }
        listener.unboundKeyPressed = { [weak self] key in self?.store.unboundKeyHint = key }
        listener.visible = { [weak self] in self?.overlay?.isVisible == true }
        listener.bound = { [weak self] code in self?.store.binding(for: code) != nil }
        listener.maximumDuration = { [weak self] in self?.store.tapDuration ?? 0.5 }
        listener.overlayContains = { [weak self] point in
            guard let frame = self?.overlay?.frame, let primary = NSScreen.screens.first else { return false }
            // Quartz uses a top-left origin; AppKit uses a bottom-left origin.
            return frame.contains(NSPoint(x: point.x, y: primary.frame.maxY - point.y))
        }
        listener.toggle = { [weak self] in self?.toggleOverlay() }
        listener.dismiss = { [weak self] in self?.hideOverlay() }
        listener.outsideClick = { [weak self] in self?.hideOverlay(restoreFocus: false) }
        listener.launch = { [weak self] code in self?.launch(code) }
        listener.failed = { [weak self] in
            self?.store.listenerReady = false
            self?.store.listenerMessage = "全局监听已断开，请在设置中重新连接。"
        }
        store.$errorMessage.compactMap { $0 }.receive(on: RunLoop.main).sink { [weak self] message in
            self?.presentError(message)
        }.store(in: &subscriptions)
        store.$paused.dropFirst().sink { [weak self] paused in
            guard let self = self else { return }
            self.hideOverlay()
            if paused {
                self.listener.stop()
                self.store.listenerReady = false
                self.store.listenerMessage = "监听已暂停。"
            } else {
                // @Published emits before paused is updated; reconnect afterwards.
                DispatchQueue.main.async { [weak self] in self?.connectListener() }
            }
        }.store(in: &subscriptions)
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.listener.resetGesture(); self?.hideOverlay(restoreFocus: false)
            })
        }
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.store.updateFrontApplication(NSWorkspace.shared.frontmostApplication)
            self.listener.resetGesture()
            if let app = NSWorkspace.shared.frontmostApplication, self.session.isActive,
               app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
               app.processIdentifier != self.overlayApplication?.processIdentifier {
                self.hideOverlay(restoreFocus: false)
            }
            if !self.store.listenerReady { self.connectListener() }
        })
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.reconnect()
            })
        }
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.hideOverlay(restoreFocus: false)
        })
        store.updateFrontApplication(NSWorkspace.shared.frontmostApplication)
        connectListener()
        if !UserDefaults.standard.bool(forKey: "hasLaunched") || !store.listenerReady {
            UserDefaults.standard.set(true, forKey: "hasLaunched")
            openSettings(store.listenerReady ? .bindings : .general)
        }
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        if !store.listenerReady { connectListener() }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings(); return true
    }
    func applicationWillTerminate(_ notification: Notification) {
        presentation?.cancel()
        listener.stop(force: true)
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
    }
    private func setupApplicationMenu() {
        let bar = NSMenu()
        let appItem = NSMenuItem()
        let menu = NSMenu(title: "CommandDock")
        let settings = NSMenuItem(title: "CommandDock 设置…", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 CommandDock", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        appItem.submenu = menu
        bar.addItem(appItem)
        // Text fields in a manually created AppKit app use the responder chain
        // for standard editing commands, including in SwiftUI sheets.
        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem()
        editItem.submenu = edit
        bar.addItem(editItem)
        NSApp.mainMenu = bar
    }
    private func setupMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "command", accessibilityDescription: "CommandDock")
        let menu = NSMenu()
        menu.delegate = self
        menuStatus.isEnabled = false
        menu.addItem(menuStatus)
        addItem("显示浮窗", action: #selector(showFromMenu), to: menu)
        addItem("按键绑定…", action: #selector(showBindings), to: menu)
        addItem("通用设置…", action: #selector(showSettings), to: menu)
        menu.addItem(.separator())
        pauseItem.target = self
        pauseItem.action = #selector(togglePause)
        menu.addItem(pauseItem)
        addItem("重新连接键盘监听", action: #selector(reconnect), to: menu)
        menu.addItem(.separator())
        updater = AppUpdater(menu: menu, statusItem: statusItem)
        addItem("退出 CommandDock", action: #selector(quit), to: menu)
        statusItem.menu = menu
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menuStatus.title = store.listenerStatus
        pauseItem.title = store.paused ? "恢复全局呼出" : "暂停全局呼出"
    }
    private func addItem(_ title: String, action: Selector, to menu: NSMenu) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self; menu.addItem(item)
    }
    @objc private func showFromMenu() {
        if settingsWindow?.attachedSheet != nil {
            NSApp.activate(ignoringOtherApps: true)
            settingsWindow?.makeKeyAndOrderFront(nil)
            return
        }
        settingsWindow?.orderOut(nil)
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            previousApplication?.activate(options: .activateIgnoringOtherApps)
        }
        beginSession(delay: 0, measure: false)
    }
    private func toggleOverlay() {
        if session.isActive {
            hideOverlay()
        } else {
            beginSession(delay: store.blindLaunchEnabled ? store.hintDelay : 0, measure: store.blindLaunchEnabled)
        }
    }
    private func beginSession(delay: Double, measure: Bool, fromSettings: Bool = false) {
        hideOverlay(restoreFocus: false)
        listener.prepareLocalSession()
        let front = NSWorkspace.shared.frontmostApplication
        if fromSettings {
            // On dismissal AppKit returns keyboard focus to the settings window.
            overlayApplication = .current
        } else {
            overlayApplication = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? previousApplication : front
        }
        session.begin()
        sessionStartedAt = ProcessInfo.processInfo.systemUptime
        measuringSession = measure
        schedulePresentation(delay: delay)
    }
    private func schedulePresentation(delay: Double) {
        guard session.phase == .waiting else { return }
        presentation?.cancel()
        let token = session.presentationToken
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.session.phase == .waiting,
                  self.session.presentationToken == token else { return }
            // Workspace notifications can arrive after the timer. Recheck the
            // foreground app so a stale hint cannot steal focus even briefly.
            if let front = NSWorkspace.shared.frontmostApplication,
               front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
               front.processIdentifier != self.overlayApplication?.processIdentifier {
                self.hideOverlay(restoreFocus: false)
                return
            }
            guard self.session.reveal(token: token) else { return }
            self.presentation = nil
            self.showOverlay()
        }
        presentation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
    private func launch(_ code: UInt16) {
        let foreground = overlayApplication
        hideOverlay(restoreFocus: false, launched: true)
        // Application lookup and launch stay outside Quartz's event callback.
        DispatchQueue.main.async { [weak self] in self?.store.launch(code, foregroundApplication: foreground) }
    }
    private func showOverlay() {
        if overlay == nil {
            overlay = LauncherPanel.make(store: store, delegate: self,
                launch: { [weak self] in self?.launch($0) },
                dismiss: { [weak self] in self?.hideOverlay() },
                manageBindings: { [weak self] in self?.showBindings() },
                editBinding: { [weak self] key in self?.openSettings(.bindings, editing: key) })
        }
        guard let overlay = overlay,
              let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main else {
            hideOverlay(restoreFocus: false)
            return
        }
        overlay.place(in: screen.visibleFrame)
        overlay.makeKeyAndOrderFront(nil)
        listener.updateOverlayMonitoring()
    }
    private func hideOverlay(restoreFocus: Bool = true, launched: Bool = false) {
        let wasVisible = overlay?.isVisible == true
        let beforeHint = session.phase == .waiting
        if session.isActive && measuringSession {
            if launched {
                store.experiment.recordLaunch(beforeHint: beforeHint,
                    responseTime: ProcessInfo.processInfo.systemUptime - sessionStartedAt)
            } else { store.experiment.recordCancellation() }
        }
        session.end()
        presentation?.cancel(); presentation = nil
        measuringSession = false
        let previous = overlayApplication
        overlayApplication = nil
        overlay?.orderOut(nil)
        if store.unboundKeyHint != nil { store.unboundKeyHint = nil }
        listener.updateOverlayMonitoring()
        if restoreFocus && wasVisible, let previous = previous, !previous.isTerminated,
           LauncherFocusPolicy.shouldRestore(previous: previous.processIdentifier,
               current: NSWorkspace.shared.frontmostApplication?.processIdentifier,
               launcher: ProcessInfo.processInfo.processIdentifier) {
            previous.activate(options: .activateIgnoringOtherApps)
        }
    }
    @objc private func showBindings() { openSettings(.bindings) }
    @objc private func showSettings() { openSettings(.general) }

    private func openSettings(_ tab: SettingsNavigation.Tab, editing key: KeyboardKey? = nil) {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApplication = front
        }
        hideOverlay(restoreFocus: false); listener.resetGesture()
        store.refreshApplicationCache()
        if settingsWindow?.attachedSheet == nil { settingsNavigation.tab = tab }
        if settingsWindow == nil {
            let view = SettingsView(store: store, navigation: settingsNavigation,
                retryPermission: { [weak self] in self?.reconnect() },
                requestPermission: { [weak self] in self?.listener.requestPermission() },
                preview: { [weak self] in self?.beginSession(delay: 0, measure: false, fromSettings: true) })
            let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1080, height: 700)
            let size = CGSize(width: min(1048, screen.width - 24), height: min(570, screen.height - 54))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled,.closable,.miniaturizable,.resizable], backing: .buffered, defer: false)
            window.title = "CommandDock 设置"; window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view); window.delegate = self; window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        if let key, settingsWindow?.attachedSheet == nil { settingsNavigation.editingKey = key }
    }
    @objc private func reconnect() {
        hideOverlay()
        listener.stop(force: true)
        connectListener()
    }
    private func connectListener() {
        guard !store.paused else { return }
        let ready = listener.start()
        if store.listenerReady != ready { store.listenerReady = ready }
        if store.listenerMessage != listener.failureReason { store.listenerMessage = listener.failureReason }
    }
    @objc private func togglePause() { store.paused.toggle() }
    @objc private func quit() { NSApp.terminate(nil) }
    func windowWillClose(_ notification: Notification) { listener.resetGesture() }
    func windowDidResignKey(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === overlay, session.isActive {
            hideOverlay(restoreFocus: false)
        }
    }
    private func presentError(_ message: String) {
        guard !showingError else { return }
        hideOverlay(restoreFocus: false); showingError = true
        let alert = NSAlert(); alert.messageText = "CommandDock"; alert.informativeText = message
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true); alert.runModal()
        store.errorMessage = nil; showingError = false
    }
}
