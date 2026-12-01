import AppKit
import XCTest
import CommandDockCore
@testable import CommandDock

final class EventListenerTests: XCTestCase {
    private func key(_ code: UInt16, down: Bool = true, modifiers: CGEventFlags = [], repeatKey: Bool = false) -> CGEvent {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
        event.flags = modifiers
        event.setIntegerValueField(.keyboardEventAutorepeat, value: repeatKey ? 1 : 0)
        return event
    }

    private func flags(_ code: UInt16, modifiers: CGEventFlags, at seconds: Double) -> CGEvent {
        let event = key(code, modifiers: modifiers)
        event.type = .flagsChanged
        event.timestamp = UInt64(seconds * 1_000_000_000)
        return event
    }

    private func localKey(_ code: UInt16, down: Bool = true, modifiers: NSEvent.ModifierFlags = [], repeatKey: Bool = false, windowNumber: Int = 0) -> NSEvent {
        NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero,
            modifierFlags: modifiers, timestamp: 1, windowNumber: windowNumber, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: repeatKey, keyCode: code)!
    }

    private func consumesKey(_ code: UInt16, in listener: EventListener, local: Bool, down: Bool = true, repeatKey: Bool = false) -> Bool {
        if local {
            return listener.handleLocalEvent(localKey(code, down: down, repeatKey: repeatKey)) == nil
        }
        return listener.handle(down ? .keyDown : .keyUp, key(code, down: down, repeatKey: repeatKey)) == nil
    }

    func testLocalAndGlobalReservedKeysAndShortcutsActuallyPassThrough() {
        for local in [false, true] {
            for code: UInt16 in [48, 36, 51, 123, 122, 8] {
                let listener = EventListener()
                var active = true
                var dismissals = 0
                listener.active = { active }
                listener.dismiss = { active = false; dismissals += 1 }
                listener.launch = { _ in XCTFail("Shortcut must not launch a binding") }
                listener.unboundKeyPressed = { _ in XCTFail("Reserved keys and shortcuts must not show binding feedback") }
                listener.bound = { _ in true }
                if local {
                    XCTAssertNotNil(listener.handleLocalEvent(localKey(code, modifiers: code == 8 ? .command : [])))
                    XCTAssertNotNil(listener.handleLocalEvent(localKey(code, down: false)))
                } else {
                    XCTAssertTrue(listener.handle(.keyDown, key(code, modifiers: code == 8 ? .maskCommand : [])) != nil)
                    XCTAssertTrue(listener.handle(.keyUp, key(code, down: false)) != nil)
                }
                XCTAssertFalse(active)
                XCTAssertEqual(dismissals, 1)
            }
        }
    }

    func testBothPathsLaunchOnceAndConsumeRepeatAndReleaseAfterSessionEnds() {
        for local in [false, true] {
            let listener = EventListener()
            var active = true
            var launches: [UInt16] = []
            listener.enabled = { active }
            listener.active = { active }
            listener.bound = { $0 == 12 }
            listener.dismiss = { XCTFail("Launch must not restore old focus") }
            listener.launch = { launches.append($0); active = false }
            if local {
                XCTAssertNil(listener.handleLocalEvent(localKey(12)))
                XCTAssertNil(listener.handleLocalEvent(localKey(12, repeatKey: true)))
                XCTAssertNil(listener.handleLocalEvent(localKey(12, down: false)))
            } else {
                XCTAssertTrue(listener.handle(.keyDown, key(12)) == nil)
                XCTAssertTrue(listener.handle(.keyDown, key(12, repeatKey: true)) == nil)
                XCTAssertTrue(listener.handle(.keyUp, key(12, down: false)) == nil)
            }
            XCTAssertEqual(launches, [12])
        }
    }

    func testCommandReleaseArmsBeforeTheVeryNextEventAndNeverPresentsAfterLaunch() {
        let listener = EventListener()
        var session = LauncherSession()
        var token: UInt64 = 0
        var launches = 0
        listener.active = { session.isActive }
        listener.bound = { $0 == 12 }
        listener.toggle = { token = session.begin() }
        listener.launch = { _ in launches += 1; session.end() }
        _ = listener.handle(.flagsChanged, flags(55, modifiers: .maskCommand, at: 1))
        _ = listener.handle(.flagsChanged, flags(55, modifiers: [], at: 1.1))
        XCTAssertEqual(session.phase, .waiting)
        XCTAssertTrue(listener.handle(.keyDown, key(12)) == nil)
        XCTAssertEqual(launches, 1)
        XCTAssertFalse(session.reveal(token: token))
    }

    func testCommandTapRecoversFromMissedReleasesButStillRejectsHeldInputs() {
        var heldKeys: Set<UInt16> = [12]
        var heldButtons: Set<Int> = [0]
        let listener = EventListener(keyIsDown: { heldKeys.contains($0) }, mouseButtonIsDown: { heldButtons.contains($0) })
        var toggles = 0
        listener.toggle = { toggles += 1 }
        _ = listener.handle(.keyDown, key(12))
        let mouseDown = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left)!
        _ = listener.handle(.leftMouseDown, mouseDown)

        _ = listener.handle(.flagsChanged, flags(55, modifiers: .maskCommand, at: 1))
        _ = listener.handle(.flagsChanged, flags(55, modifiers: [], at: 1.1))
        XCTAssertEqual(toggles, 0)

        heldButtons.removeAll()
        _ = listener.handle(.flagsChanged, flags(55, modifiers: .maskCommand, at: 2))
        _ = listener.handle(.flagsChanged, flags(55, modifiers: [], at: 2.1))
        XCTAssertEqual(toggles, 0)

        heldKeys.removeAll()
        _ = listener.handle(.flagsChanged, flags(55, modifiers: .maskCommand, at: 3))
        _ = listener.handle(.flagsChanged, flags(55, modifiers: [], at: 3.1))
        XCTAssertEqual(toggles, 1)
    }

    func testResetWhileCommandIsHeldDoesNotBlockTheNextCommandTap() {
        let listener = EventListener(keyIsDown: { $0 == 55 }, mouseButtonIsDown: { _ in false })
        var toggles = 0
        listener.toggle = { toggles += 1 }

        listener.resetGesture()
        _ = listener.handle(.flagsChanged, flags(55, modifiers: [], at: 1))
        XCTAssertEqual(toggles, 0)

        _ = listener.handle(.flagsChanged, flags(55, modifiers: .maskCommand, at: 2))
        _ = listener.handle(.flagsChanged, flags(55, modifiers: [], at: 2.1))
        XCTAssertEqual(toggles, 1)
    }

    func testPendingSessionCancelsOnModifierAndDoesNotReopenOnRelease() {
        let listener = EventListener()
        var active = true
        var toggles = 0
        listener.active = { active }
        listener.dismiss = { active = false }
        listener.toggle = { toggles += 1 }
        _ = listener.handle(.flagsChanged, flags(55, modifiers: .maskCommand, at: 1))
        _ = listener.handle(.flagsChanged, flags(55, modifiers: [], at: 1.1))
        XCTAssertFalse(active)
        XCTAssertEqual(toggles, 0)
    }

    func testManualPreviewStillRoutesKeysWhenGlobalTriggerIsPaused() {
        let listener = EventListener()
        listener.enabled = { false }
        listener.active = { true }
        listener.bound = { $0 == 12 }
        var launches = 0
        listener.launch = { _ in launches += 1 }
        XCTAssertTrue(listener.handle(.keyDown, key(12)) == nil)
        XCTAssertEqual(launches, 1)
        XCTAssertTrue(listener.handle(.keyUp, key(12, down: false)) == nil)
    }

    func testUnboundPendingKeyRevealsHintAndConsumesRelease() {
        let listener = EventListener()
        var session = LauncherSession()
        let token = session.begin()
        listener.active = { session.isActive }
        listener.visible = { session.phase == .visible }
        listener.reveal = { XCTAssertTrue(session.reveal(token: token)) }
        XCTAssertTrue(listener.handle(.keyDown, key(0)) == nil)
        XCTAssertEqual(session.phase, .visible)
        XCTAssertTrue(listener.handle(.keyUp, key(0, down: false)) == nil)
    }

    func testUnboundFeedbackOncePerPressAndOnlyDuringSession() {
        for local in [false, true] {
            let listener = EventListener()
            var visible = false
            var active = true
            var keys: [UInt16] = []
            var reveals = 0
            listener.active = { active }
            listener.visible = { visible }
            listener.unboundKeyPressed = { keys.append($0.code) }
            listener.reveal = { reveals += 1; visible = true }
            for _ in 0..<2 {
                XCTAssertTrue(consumesKey(0, in: listener, local: local))
                XCTAssertTrue(consumesKey(0, in: listener, local: local, repeatKey: true))
                XCTAssertTrue(consumesKey(0, in: listener, local: local, down: false))
            }
            active = false
            XCTAssertFalse(consumesKey(0, in: listener, local: local))
            XCTAssertEqual(keys, [0, 0])
            XCTAssertEqual(reveals, 1)
        }
    }

    func testFreshPressAfterMissedReleasePassesThroughAfterLaunch() {
        for local in [false, true] {
            let listener = EventListener()
            var active = true
            listener.active = { active }
            listener.bound = { $0 == 12 }
            listener.launch = { _ in active = false }
            listener.unboundKeyPressed = { _ in XCTFail("A bound key must not prompt for a binding") }
            XCTAssertTrue(consumesKey(12, in: listener, local: local))
            XCTAssertTrue(consumesKey(12, in: listener, local: local, repeatKey: true))
            // The key-up went to the launched application.
            XCTAssertFalse(consumesKey(12, in: listener, local: local))
            XCTAssertFalse(consumesKey(12, in: listener, local: local, down: false))
        }
    }

    func testMouseClickCancelsPendingSessionWithoutSwallowingClick() {
        let listener = EventListener()
        var active = true
        listener.active = { active }
        listener.visible = { false }
        listener.dismiss = { XCTFail("An outside click must not restore old focus") }
        listener.outsideClick = { active = false }
        let event = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left)!
        XCTAssertTrue(listener.handle(.leftMouseDown, event) != nil)
        XCTAssertFalse(active)
    }
    func testCustomShortcutConsumesRepeatAndReleaseAndWaitsForModifierRelease() {
        let listener = EventListener()
        listener.triggerMode = { .shortcut }
        var active = false
        var toggles = 0
        listener.active = { active }
        listener.toggle = { active.toggle(); toggles += 1 }
        listener.dismiss = { active = false }
        _ = listener.handle(.flagsChanged, flags(59, modifiers: .maskControl, at: 1))
        _ = listener.handle(.flagsChanged, flags(58, modifiers: [.maskControl, .maskAlternate], at: 1.1))
        XCTAssertNil(listener.handle(.keyDown, key(49, modifiers: [.maskControl, .maskAlternate])))
        XCTAssertTrue(active)
        XCTAssertNil(listener.handle(.keyDown, key(49, modifiers: [.maskControl, .maskAlternate], repeatKey: true)))
        XCTAssertNil(listener.handle(.keyUp, key(49, down: false, modifiers: [.maskControl, .maskAlternate])))
        _ = listener.handle(.flagsChanged, flags(58, modifiers: .maskControl, at: 1.2))
        XCTAssertTrue(active)
        _ = listener.handle(.flagsChanged, flags(59, modifiers: [], at: 1.3))
        XCTAssertTrue(active)
        XCTAssertEqual(toggles, 1)
        // Using the same shortcut again dismisses, without reopening on keyDown.
        _ = listener.handle(.flagsChanged, flags(59, modifiers: .maskControl, at: 2))
        _ = listener.handle(.flagsChanged, flags(58, modifiers: [.maskControl, .maskAlternate], at: 2.1))
        XCTAssertNil(listener.handle(.keyDown, key(49, modifiers: [.maskControl, .maskAlternate])))
        XCTAssertFalse(active)
        XCTAssertEqual(toggles, 1)
    }

    func testDisabledTriggerPassesCustomShortcutThrough() {
        let listener = EventListener()
        listener.triggerMode = { .shortcut }
        listener.enabled = { false }
        listener.toggle = { XCTFail("Excluded application must not trigger") }
        XCTAssertTrue(listener.handle(.keyDown, key(49, modifiers: [.maskControl, .maskAlternate])) != nil)
        XCTAssertTrue(listener.handle(.keyUp, key(49, down: false)) != nil)
    }

    func testRecordedShortcutUsesTheSamePhysicalKeyAndModifiersAsTheGlobalTrigger() throws {
        let shortcut = try XCTUnwrap(CustomHotKey(recording: localKey(12, modifiers: [.option, .shift, .capsLock])))
        let listener = EventListener()
        listener.triggerMode = { .shortcut }
        listener.customHotKey = { shortcut }
        var toggles = 0
        listener.toggle = { toggles += 1 }
        XCTAssertNil(listener.handle(.keyDown, key(12, modifiers: [.maskAlternate, .maskShift])))
        XCTAssertEqual(toggles, 1)
        XCTAssertNil(CustomHotKey(recording: localKey(12)))
        XCTAssertNil(CustomHotKey(recording: localKey(12, modifiers: .shift)))
        XCTAssertNil(CustomHotKey(recording: localKey(12, modifiers: [.control, .function])))
        XCTAssertNil(CustomHotKey(recording: localKey(123, modifiers: .command)))
    }

    func testRecorderHandlesCancellationWindowChangesAndHeldShortcutWithoutActivatingAWindow() {
        final class SettingsWindow: NSWindow {
            override var isKeyWindow: Bool { true }
        }
        _ = NSApplication.shared
        let window = SettingsWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                                    styleMask: [.titled], backing: .buffered, defer: false)
        let recorder = ShortcutRecorderButton(frame: window.contentView!.bounds)
        window.contentView?.addSubview(recorder)
        var captured: [CustomHotKey] = []
        var hint: String?
        recorder.save = { captured.append($0) }
        recorder.hint = { hint = $0 }
        let valid = localKey(12, modifiers: .command, windowNumber: window.windowNumber)
        let invalid = localKey(12, windowNumber: window.windowNumber)
        recorder.toggleRecording()
        XCTAssertNil(recorder.handleRecordingEvent(invalid))
        XCTAssertNotNil(hint)
        XCTAssertNil(recorder.handleRecordingEvent(localKey(53, windowNumber: window.windowNumber)))
        XCTAssertNotNil(recorder.handleRecordingEvent(valid))
        recorder.toggleRecording()
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertNotNil(recorder.handleRecordingEvent(valid))
        XCTAssertTrue(captured.isEmpty)

        recorder.toggleRecording()
        XCTAssertNil(recorder.handleRecordingEvent(valid))
        XCTAssertNil(recorder.handleRecordingEvent(localKey(12, modifiers: .command, repeatKey: true, windowNumber: window.windowNumber)))
        XCTAssertNil(recorder.handleRecordingEvent(localKey(12, down: false, windowNumber: window.windowNumber)))
        XCTAssertNotNil(recorder.handleRecordingEvent(valid))
        XCTAssertNil(hint)
        XCTAssertEqual(captured, [CustomHotKey(code: 12, modifiers: KeyModifiers.command.rawValue)])
    }

    func testTypingBetweenCommandTapsCancelsDoubleTap() {
        let listener = EventListener()
        listener.triggerMode = { .doubleCommand }
        var toggles = 0
        listener.toggle = { toggles += 1 }
        _ = listener.handle(.flagsChanged, flags(55, modifiers: .maskCommand, at: 1))
        _ = listener.handle(.flagsChanged, flags(55, modifiers: [], at: 1.05))
        _ = listener.handle(.keyDown, key(12))
        _ = listener.handle(.keyUp, key(12, down: false))
        _ = listener.handle(.flagsChanged, flags(55, modifiers: .maskCommand, at: 1.1))
        _ = listener.handle(.flagsChanged, flags(55, modifiers: [], at: 1.15))
        XCTAssertEqual(toggles, 0)
        _ = listener.handle(.flagsChanged, flags(55, modifiers: .maskCommand, at: 1.2))
        _ = listener.handle(.flagsChanged, flags(55, modifiers: [], at: 1.25))
        XCTAssertEqual(toggles, 1)
    }

}
