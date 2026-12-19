import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import ServiceManagement
import StageCycleCore
import UniformTypeIdentifiers

private func stageCycleHotKeyHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return noErr }

    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )

    guard status == noErr else { return status }

    let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
    DispatchQueue.main.async {
        delegate.handleHotKey(hotKeyID.id)
    }

    return noErr
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let controller = StageManagerController()
    private let shortcutCapture = ShortcutCapturePanel()
    private var statusItem: NSStatusItem?
    private var eventHandler: EventHandlerRef?
    private var nextHotKeyRef: EventHotKeyRef?
    private var previousHotKeyRef: EventHotKeyRef?
    private var nextShortcut = KeyboardShortcut.nextDefault
    private var previousShortcut = KeyboardShortcut.previousDefault
    private var statusMenuItem: NSMenuItem?
    private var nextMenuItem: NSMenuItem?
    private var previousMenuItem: NSMenuItem?
    private var launchAtLoginMenuItem: NSMenuItem?
    private var accessibilityMenuItem: NSMenuItem?
    private var nextHotKeyRegistrationStatus: OSStatus = noErr
    private var previousHotKeyRegistrationStatus: OSStatus = noErr
    private var lastAccessibilityTrusted = false
    private var appActivationObserver: NSObjectProtocol?
    private var activationIssueObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        StageCycleLog.write("launched bundle=\(Bundle.main.bundleURL.path); bundleID=\(Bundle.main.bundleIdentifier ?? "(nil)"); accessibilityTrusted=\(AXIsProcessTrusted()); loginStatus=\(SMAppService.mainApp.status)")
        controller.prepare()
        nextShortcut = loadShortcut(
            keyCodeKey: DefaultsKey.shortcutKeyCode,
            modifiersKey: DefaultsKey.shortcutModifiers,
            displayKeyKey: DefaultsKey.shortcutDisplayKey,
            default: .nextDefault
        )
        previousShortcut = loadShortcut(
            keyCodeKey: DefaultsKey.previousShortcutKeyCode,
            modifiersKey: DefaultsKey.previousShortcutModifiers,
            displayKeyKey: DefaultsKey.previousShortcutDisplayKey,
            default: .previousDefault
        )

        installMenuBarItem()
        installEventHandler()
        appActivationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: NSApp,
            queue: .main
        ) { [weak self] _ in
            self?.updateAccessibilityMenuItem()
        }
        activationIssueObserver = NotificationCenter.default.addObserver(
            forName: .stageCycleActivationIssue,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let message = notification.userInfo?["message"] as? String else { return }
            self?.updateStatus(message)
            NSSound.beep()
        }

        let nextStatus = registerGlobalShortcut(nextShortcut, id: nextHotKeyID)
        let previousStatus = registerGlobalShortcut(previousShortcut, id: previousHotKeyID)

        if nextStatus != noErr {
            updateStatus("Could not register next-stage shortcut (\(nextStatus)).")
        } else if previousStatus != noErr {
            updateStatus("Could not register previous-stage shortcut (\(previousStatus)).")
        } else {
            updateStatus("Ready")
        }
        updateLaunchAtLoginMenuItem()
        updateAccessibilityMenuItem()
        if !AXIsProcessTrusted() {
            updateStatus("Accessibility permission required")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        unregisterGlobalShortcut(id: nextHotKeyID)
        unregisterGlobalShortcut(id: previousHotKeyID)
        if let eventHandler { RemoveEventHandler(eventHandler) }
        if let appActivationObserver {
            NotificationCenter.default.removeObserver(appActivationObserver)
        }
        if let activationIssueObserver {
            NotificationCenter.default.removeObserver(activationIssueObserver)
        }
        StageCycleLog.flush()
    }

    func menuWillOpen(_ menu: NSMenu) {
        updateLaunchAtLoginMenuItem()
        updateAccessibilityMenuItem()
        updateShortcutMenuTitles()
    }

    func handleHotKey(_ id: UInt32) {
        switch id {
        case nextHotKeyID:
            cycle(.next)
        case previousHotKeyID:
            cycle(.previous)
        default:
            break
        }
    }

    @objc private func cycleNextFromMenu() {
        cycle(.next)
    }

    @objc private func cyclePreviousFromMenu() {
        cycle(.previous)
    }

    @objc private func changeNextShortcut() {
        changeShortcut(for: .next)
    }

    @objc private func changePreviousShortcut() {
        changeShortcut(for: .previous)
    }

    private func changeShortcut(for direction: StageDirection) {
        let previousShortcut = shortcut(for: direction)
        unregisterGlobalShortcut(id: direction.hotKeyID)
        updateStatus("Press a new \(direction.actionName)-stage shortcut…")

        shortcutCapture.present { [weak self] selectedShortcut in
            guard let self else { return }

            guard let selectedShortcut else {
                let status = self.registerGlobalShortcut(previousShortcut, id: direction.hotKeyID)
                self.updateStatus(status == noErr ? "Shortcut unchanged" : "Could not restore previous shortcut (\(status)).")
                return
            }

            let otherDirection: StageDirection = direction == .next ? .previous : .next
            guard !selectedShortcut.matches(self.shortcut(for: otherDirection)) else {
                _ = self.registerGlobalShortcut(previousShortcut, id: direction.hotKeyID)
                self.updateStatus("That shortcut is already assigned to the other direction.")
                NSSound.beep()
                return
            }

            let status = self.registerGlobalShortcut(selectedShortcut, id: direction.hotKeyID)
            if status == noErr {
                self.updateStatus("\(direction.actionName.capitalized) shortcut updated")
            } else {
                _ = self.registerGlobalShortcut(previousShortcut, id: direction.hotKeyID)
                self.updateStatus("Shortcut unavailable (\(status)); previous shortcut restored")
            }
        }
    }

    @objc private func requestAccessibilityAccess() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        StageCycleLog.write("Accessibility prompt requested; trusted=\(trusted)")
        updateAccessibilityMenuItem()
        updateStatus(trusted
            ? "Accessibility access is already granted."
            : "Allow StageCycle in System Settings → Privacy & Security → Accessibility.")
    }

    private func updateAccessibilityMenuItem() {
        let trusted = AXIsProcessTrusted()
        accessibilityMenuItem?.title = trusted
            ? "Accessibility Access (Granted)"
            : "Accessibility Access (Required…)"
        accessibilityMenuItem?.state = trusted ? .on : .off

        if trusted != lastAccessibilityTrusted {
            if trusted {
                controller.prepare()
                updateStatus("Accessibility access granted; preparing Stage Manager…")
            } else {
                updateStatus("Accessibility permission required")
            }
        }
        lastAccessibilityTrusted = trusted
    }

    @objc private func resetStageOrder() {
        let alert = NSAlert()
        alert.messageText = "Reset Stage Order?"
        alert.informativeText = "StageCycle will rebuild its circular order from the currently visible Stage Manager groups. The next and previous shortcuts will remain unchanged."
        alert.addButton(withTitle: "Reset Order")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        controller.resetOrder { [weak self] in
            self?.updateStatus("Stage order reset.")
        }
    }

    @objc private func exportDiagnosticReport() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "StageCycle-Diagnostics.txt"
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            self.makeDiagnosticReport { report in
                do {
                    try report.write(to: url, atomically: true, encoding: .utf8)
                    StageCycleLog.write("diagnostic report exported")
                    self.updateStatus("Diagnostic report exported.")
                } catch {
                    StageCycleLog.write("diagnostic report export failed: \(error.localizedDescription)")
                    self.updateStatus("Could not export diagnostic report: \(error.localizedDescription)")
                }
            }
        }
    }

    @objc private func copyDiagnosticReport() {
        makeDiagnosticReport { [weak self] report in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(report, forType: .string)
            self?.updateStatus("Diagnostic report copied to the clipboard.")
            StageCycleLog.write("diagnostic report copied")
        }
    }

    private func makeDiagnosticReport(completion: @escaping (String) -> Void) {
        controller.diagnosticSummary { summary in
            StageCycleLog.flush()
            let rawLog = (try? String(contentsOf: StageCycleLog.fileURL, encoding: .utf8)) ?? "No diagnostic log is available."
            let sanitizedLog = rawLog.replacingOccurrences(of: NSHomeDirectory(), with: "~")
            #if arch(arm64)
            let architecture = "Apple Silicon (arm64)"
            #elseif arch(x86_64)
            let architecture = "Intel (x86_64)"
            #else
            let architecture = "Unknown"
            #endif
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"
            let appBundlePath = Bundle.main.bundleURL.path
            let appTranslocated = appBundlePath.contains("/AppTranslocation/")
            let windowManagerFound = NSWorkspace.shared.runningApplications.contains {
                $0.bundleIdentifier == "com.apple.WindowManager"
                    || $0.localizedName?.caseInsensitiveCompare("WindowManager") == .orderedSame
            }
            let report = """
            StageCycle diagnostic report
            Generated: \(ISO8601DateFormatter().string(from: Date()))
            StageCycle version: \(version)
            Bundle identifier: \(Bundle.main.bundleIdentifier ?? "Unknown")
            macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)
            Architecture: \(architecture)
            Accessibility trusted: \(AXIsProcessTrusted())
            Accessibility messaging timeout: \(stageCycleAXMessagingTimeout)s per element
            App Translocation detected: \(appTranslocated)
            WindowManager process found: \(windowManagerFound)
            Private AX window-ID bridge resolved: \(axWindowIDLookup != nil)
            Next shortcut registration status: \(self.nextHotKeyRegistrationStatus)
            Previous shortcut registration status: \(self.previousHotKeyRegistrationStatus)
            Launch at Login: \(SMAppService.mainApp.status)

            --- Cached runtime state ---
            \(summary)

            --- Diagnostic log (home-directory paths redacted) ---
            \(sanitizedLog)
            """
            completion(report)
        }
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        let statusBefore = service.status
        StageCycleLog.write("Launch at Login requested; status before=\(statusBefore)")

        do {
            switch statusBefore {
            case .enabled, .requiresApproval:
                try service.unregister()
                updateStatus("Launch at Login disabled (\(service.status))")
            case .notRegistered, .notFound:
                // On macOS 27, a never-registered main app may report .notFound.
                // Attempt registration rather than treating that state as fatal.
                try service.register()
                let statusAfter = service.status
                switch statusAfter {
                case .enabled:
                    updateStatus("Launch at Login enabled")
                case .requiresApproval:
                    SMAppService.openSystemSettingsLoginItems()
                    updateStatus("Approve StageCycle in System Settings → Login Items")
                case .notRegistered:
                    updateStatus("Registration returned, but Launch at Login remains disabled (notRegistered).")
                case .notFound:
                    updateStatus("macOS still reports the StageCycle login item as notFound after registration.")
                @unknown default:
                    updateStatus("Unexpected Launch at Login status: \(statusAfter)")
                }
            @unknown default:
                updateStatus("Could not determine Launch at Login status: \(statusBefore)")
            }
        } catch {
            StageCycleLog.write("Launch at Login error: \(error.localizedDescription); status=\(service.status)")
            updateStatus("Launch at Login: \(error.localizedDescription) [\(service.status)]")
            if service.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            }
        }

        StageCycleLog.write("Launch at Login status after=\(service.status)")
        updateLaunchAtLoginMenuItem()
    }

    @objc private func openDiagnosticLog() {
        StageCycleLog.flush()
        let url = StageCycleLog.fileURL
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if !FileManager.default.fileExists(atPath: url.path) {
                try Data().write(to: url)
            }
            NSWorkspace.shared.open(url)
        } catch {
            updateStatus("Could not open diagnostic log: \(error.localizedDescription)")
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func cycle(_ direction: StageDirection) {
        StageCycleLog.write("requested action=\(direction.actionName)")
        let completion: (Result<String, Error>) -> Void = { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                StageCycleLog.write("\(message)")
                self.updateStatus(message)
            case .failure(let error):
                StageCycleLog.write("action failed: \(error.localizedDescription)")
                self.updateStatus(error.localizedDescription)
                NSSound.beep()
            }
        }

        switch direction {
        case .next:
            controller.cycleNext(completion: completion)
        case .previous:
            controller.cyclePrevious(completion: completion)
        }
    }

    private func shortcut(for direction: StageDirection) -> KeyboardShortcut {
        switch direction {
        case .next: return nextShortcut
        case .previous: return previousShortcut
        }
    }

    private func loadShortcut(
        keyCodeKey: String,
        modifiersKey: String,
        displayKeyKey: String,
        default defaultShortcut: KeyboardShortcut
    ) -> KeyboardShortcut {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: keyCodeKey) != nil,
              defaults.object(forKey: modifiersKey) != nil else {
            return defaultShortcut
        }

        return KeyboardShortcut(
            keyCode: UInt32(defaults.integer(forKey: keyCodeKey)),
            modifiers: UInt32(defaults.integer(forKey: modifiersKey)),
            displayKey: defaults.string(forKey: displayKeyKey)
        )
    }

    private func installMenuBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(
                systemSymbolName: "rectangle.3.group",
                accessibilityDescription: "StageCycle"
            )
            button.toolTip = "StageCycle"
        }

        let menu = NSMenu()
        menu.delegate = self

        let status = NSMenuItem(title: "Starting…", action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        let next = NSMenuItem(title: "Cycle to Next Stage", action: #selector(cycleNextFromMenu), keyEquivalent: "")
        next.target = self
        menu.addItem(next)

        let previous = NSMenuItem(title: "Cycle to Previous Stage", action: #selector(cyclePreviousFromMenu), keyEquivalent: "")
        previous.target = self
        menu.addItem(previous)

        menu.addItem(.separator())

        let changeNext = NSMenuItem(title: "Change Next Shortcut…", action: #selector(changeNextShortcut), keyEquivalent: "")
        changeNext.target = self
        menu.addItem(changeNext)

        let changePrevious = NSMenuItem(title: "Change Previous Shortcut…", action: #selector(changePreviousShortcut), keyEquivalent: "")
        changePrevious.target = self
        menu.addItem(changePrevious)

        menu.addItem(.separator())

        let launchAtLogin = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchAtLogin.target = self
        launchAtLoginMenuItem = launchAtLogin
        menu.addItem(launchAtLogin)

        let accessibility = NSMenuItem(title: "Accessibility Access…", action: #selector(requestAccessibilityAccess), keyEquivalent: "")
        accessibility.target = self
        accessibilityMenuItem = accessibility
        menu.addItem(accessibility)

        let resetOrder = NSMenuItem(title: "Reset Stage Order…", action: #selector(resetStageOrder), keyEquivalent: "")
        resetOrder.target = self
        menu.addItem(resetOrder)

        menu.addItem(.separator())
        let copyReport = NSMenuItem(title: "Copy Diagnostics", action: #selector(copyDiagnosticReport), keyEquivalent: "")
        copyReport.target = self
        menu.addItem(copyReport)

        let exportReport = NSMenuItem(title: "Export Diagnostic Report…", action: #selector(exportDiagnosticReport), keyEquivalent: "")
        exportReport.target = self
        menu.addItem(exportReport)

        let openLog = NSMenuItem(title: "Open Diagnostic Log…", action: #selector(openDiagnosticLog), keyEquivalent: "")
        openLog.target = self
        menu.addItem(openLog)

        let quitItem = NSMenuItem(title: "Quit StageCycle", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        statusItem = item
        statusMenuItem = status
        nextMenuItem = next
        previousMenuItem = previous
        updateShortcutMenuTitles()
    }

    private func updateStatus(_ message: String) {
        statusMenuItem?.title = message
        statusItem?.button?.toolTip = "StageCycle — \(message)"
    }

    private func updateShortcutMenuTitles() {
        nextMenuItem?.title = "Cycle to Next Stage (\(nextShortcut.displayString))"
        previousMenuItem?.title = "Cycle to Previous Stage (\(previousShortcut.displayString))"
    }

    private func updateLaunchAtLoginMenuItem() {
        let status = SMAppService.mainApp.status
        launchAtLoginMenuItem?.state = (status == .enabled || status == .requiresApproval) ? .on : .off
        if status == .requiresApproval {
            launchAtLoginMenuItem?.title = "Launch at Login (Approval Required…)"
        } else {
            launchAtLoginMenuItem?.title = "Launch at Login"
        }
    }

    private func installEventHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let userData = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            stageCycleHotKeyHandler,
            1,
            &eventType,
            userData,
            &eventHandler
        )

        if status != noErr {
            updateStatus("Could not install keyboard handler (\(status)).")
        }
    }

    private func registerGlobalShortcut(_ shortcut: KeyboardShortcut, id: UInt32) -> OSStatus {
        var reference: EventHotKeyRef?
        let identifier = EventHotKeyID(signature: hotKeySignature, id: id)
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            identifier,
            GetApplicationEventTarget(),
            0,
            &reference
        )

        switch id {
        case nextHotKeyID:
            nextHotKeyRegistrationStatus = status
        case previousHotKeyID:
            previousHotKeyRegistrationStatus = status
        default:
            break
        }

        guard status == noErr, let reference else { return status }

        switch id {
        case nextHotKeyID:
            nextHotKeyRef = reference
            nextShortcut = shortcut
            saveShortcut(
                shortcut,
                keyCodeKey: DefaultsKey.shortcutKeyCode,
                modifiersKey: DefaultsKey.shortcutModifiers,
                displayKeyKey: DefaultsKey.shortcutDisplayKey
            )
        case previousHotKeyID:
            previousHotKeyRef = reference
            previousShortcut = shortcut
            saveShortcut(
                shortcut,
                keyCodeKey: DefaultsKey.previousShortcutKeyCode,
                modifiersKey: DefaultsKey.previousShortcutModifiers,
                displayKeyKey: DefaultsKey.previousShortcutDisplayKey
            )
        default:
            UnregisterEventHotKey(reference)
            return OSStatus(paramErr)
        }

        updateShortcutMenuTitles()
        return noErr
    }

    private func saveShortcut(
        _ shortcut: KeyboardShortcut,
        keyCodeKey: String,
        modifiersKey: String,
        displayKeyKey: String
    ) {
        let defaults = UserDefaults.standard
        defaults.set(Int(shortcut.keyCode), forKey: keyCodeKey)
        defaults.set(Int(shortcut.modifiers), forKey: modifiersKey)
        if let displayKey = shortcut.displayKey {
            defaults.set(displayKey, forKey: displayKeyKey)
        } else {
            defaults.removeObject(forKey: displayKeyKey)
        }
    }

    private func unregisterGlobalShortcut(id: UInt32) {
        let reference: EventHotKeyRef?
        switch id {
        case nextHotKeyID:
            reference = nextHotKeyRef
            nextHotKeyRef = nil
        case previousHotKeyID:
            reference = previousHotKeyRef
            previousHotKeyRef = nil
        default:
            reference = nil
        }

        if let reference {
            UnregisterEventHotKey(reference)
        }
    }
}
