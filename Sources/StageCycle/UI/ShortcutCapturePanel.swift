import AppKit
import Carbon.HIToolbox
import Foundation

final class ShortcutCapturePanel: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private var monitor: Any?
    private var label: NSTextField?
    private var completion: ((KeyboardShortcut?) -> Void)?

    func present(completion: @escaping (KeyboardShortcut?) -> Void) {
        self.completion = completion

        let panel = NSPanel(
            contentRect: CGRect(x: 0, y: 0, width: 360, height: 132),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = "StageCycle Shortcut"
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.delegate = self

        let label = NSTextField(
            labelWithString: "Press the shortcut you want to use.\nInclude at least one modifier. Escape cancels."
        )
        label.alignment = .center
        label.font = .systemFont(ofSize: 13)
        label.frame = CGRect(x: 18, y: 22, width: 324, height: 82)

        let content = NSView(frame: CGRect(x: 0, y: 0, width: 360, height: 132))
        content.addSubview(label)
        panel.contentView = content

        self.panel = panel
        self.label = label
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.capture(event)
        }

        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        finish(nil, closePanel: false)
    }

    private func capture(_ event: NSEvent) -> NSEvent? {
        guard panel?.isKeyWindow == true else { return event }

        if event.keyCode == UInt16(kVK_Escape) {
            finish(nil)
            return nil
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var modifiers: UInt32 = 0
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }

        guard modifiers != 0 else {
            label?.stringValue = "Include Control, Option, Shift or Command.\nEscape cancels."
            return nil
        }

        let keyCode = UInt32(event.keyCode)
        let fallbackName = KeyboardShortcut.defaultKeyName(for: keyCode)
        let capturedName = fallbackName.hasPrefix("Key ")
            ? event.charactersIgnoringModifiers?.uppercased()
            : nil
        finish(KeyboardShortcut(keyCode: keyCode, modifiers: modifiers, displayKey: capturedName))
        return nil
    }

    private func finish(_ shortcut: KeyboardShortcut?, closePanel: Bool = true) {
        guard let completion else { return }
        self.completion = nil

        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }

        let panel = self.panel
        self.panel = nil
        self.label = nil
        panel?.delegate = nil
        if closePanel { panel?.close() }

        completion(shortcut)
    }
}
