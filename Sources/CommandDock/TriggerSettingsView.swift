import SwiftUI
import CommandDockCore

struct TriggerSettingsView: View {
    @ObservedObject var store: AppStore
    @State private var recordingHint: String?

    var body: some View {
        GroupBox("呼出方式") {
            VStack(alignment: .leading, spacing: 12) {
                Picker("触发方式", selection: $store.triggerMode) {
                    ForEach(TriggerMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if store.triggerMode == .shortcut {
                    HStack {
                        Text(store.customHotKey.isValid ? store.customHotKey.label : "尚未设置")
                            .font(.system(.body, design: .monospaced))
                            .accessibilityLabel("当前快捷键")
                            .accessibilityValue(store.customHotKey.isValid ? store.customHotKey.label : "尚未设置")
                        ShortcutRecorder(save: { store.customHotKey = $0 }, hint: { recordingHint = $0 })
                            .fixedSize()
                    }
                    Text(recordingHint ?? "请避开系统和其他应用已使用的组合。")
                        .font(.caption).foregroundColor(.secondary)
                } else if store.triggerMode == .doubleCommand {
                    Text("连续轻按同一侧 ⌘ 两次，两次松开间隔不超过 0.4 秒。")
                        .font(.caption).foregroundColor(.secondary)
                }
            }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ShortcutRecorder: NSViewRepresentable {
    let save: (CustomHotKey) -> Void
    let hint: (String?) -> Void

    func makeNSView(context: Context) -> ShortcutRecorderButton {
        let button = ShortcutRecorderButton(title: "录制快捷键…", target: nil, action: nil)
        button.bezelStyle = .rounded
        button.target = button
        button.action = #selector(ShortcutRecorderButton.toggleRecording)
        return button
    }

    func updateNSView(_ button: ShortcutRecorderButton, context: Context) {
        button.save = save
        button.hint = hint
    }

    static func dismantleNSView(_ button: ShortcutRecorderButton, coordinator: ()) {
        button.stopRecording()
    }
}

extension CustomHotKey {
    init?(recording event: NSEvent) {
        let flags = KeyModifiers(quartzFlags: CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue)))
        self.init(code: event.keyCode, modifiers: flags.rawValue)
        if !isValid { return nil }
    }
}

final class ShortcutRecorderButton: NSButton {
    var save: (CustomHotKey) -> Void = { _ in }
    var hint: (String?) -> Void = { _ in }
    private var monitor: Any?
    private var recordedCode: UInt16?

    @objc func toggleRecording() {
        if monitor != nil {
            let wasRecording = recordedCode == nil
            stopRecording()
            if wasRecording { return }
        }
        guard let window = window, window.isKeyWindow else { return }
        window.makeFirstResponder(self)
        title = "取消录制"
        hint("请按下新的组合键，按 Esc 取消。")
        NotificationCenter.default.addObserver(self, selector: #selector(windowResignedKey(_:)),
            name: NSWindow.didResignKeyNotification, object: window)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self else { return event }
            return self.handleRecordingEvent(event)
        }
    }

    func handleRecordingEvent(_ event: NSEvent) -> NSEvent? {
        guard monitor != nil else { return event }
        guard let window, window.isKeyWindow, event.window === window, !isHiddenOrHasHiddenAncestor else {
            stopRecording()
            return event
        }
        // A held shortcut can keep repeating after we save it (including ⌘Q).
        // Let the next fresh input through and only swallow this press's tail.
        if let recordedCode {
            if event.type == .keyDown, event.keyCode == recordedCode, event.isARepeat { return nil }
            let isRecordedRelease = event.type == .keyUp && event.keyCode == recordedCode
            if isRecordedRelease || event.type != .keyUp { stopRecording() }
            return isRecordedRelease ? nil : event
        }
        if event.type == .keyUp { return event }
        if event.type != .keyDown {
            if !bounds.contains(convert(event.locationInWindow, from: nil)) { stopRecording() }
            return event
        }
        if event.keyCode == 48 { stopRecording(); return event } // Allow Tab navigation.
        guard !event.isARepeat else { return nil }
        if event.keyCode == 53 { finishPress(event.keyCode); return nil }
        guard let shortcut = CustomHotKey(recording: event) else {
            hint("请按住 ⌃、⌥ 或 ⌘，再按一个字母、数字、标点或空格键。按 Esc 取消。")
            return nil
        }
        finishPress(event.keyCode)
        save(shortcut)
        return nil
    }

    private func finishPress(_ code: UInt16) {
        recordedCode = code
        title = "录制快捷键…"
        hint(nil)
    }

    @objc private func windowResignedKey(_ notification: Notification) { stopRecording() }

    func stopRecording() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        if recordedCode == nil {
            title = "录制快捷键…"
            hint(nil)
        }
        recordedCode = nil
    }

    override func viewDidHide() {
        super.viewDidHide()
        stopRecording()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { stopRecording() }
        super.viewWillMove(toWindow: newWindow)
    }
}
