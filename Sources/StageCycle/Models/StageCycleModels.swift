import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import StageCycleCore

let hotKeySignature: OSType = 0x53435943 // "SCYC"
let nextHotKeyID: UInt32 = 1
let previousHotKeyID: UInt32 = 2

enum DefaultsKey {
    static let order = "StageCycle.order.v3"
    static let legacyOrder = "StageCycle.order.v2"
    static let shortcutKeyCode = "StageCycle.shortcut.keyCode"
    static let shortcutModifiers = "StageCycle.shortcut.modifiers"
    static let shortcutDisplayKey = "StageCycle.shortcut.displayKey"
    static let previousShortcutKeyCode = "StageCycle.previousShortcut.keyCode"
    static let previousShortcutModifiers = "StageCycle.previousShortcut.modifiers"
    static let previousShortcutDisplayKey = "StageCycle.previousShortcut.displayKey"
}

struct KeyboardShortcut {
    let keyCode: UInt32
    let modifiers: UInt32
    let displayKey: String?

    init(keyCode: UInt32, modifiers: UInt32, displayKey: String? = nil) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.displayKey = displayKey
    }

    static let nextDefault = KeyboardShortcut(
        keyCode: UInt32(kVK_RightArrow),
        modifiers: UInt32(controlKey | optionKey | cmdKey)
    )

    static let previousDefault = KeyboardShortcut(
        keyCode: UInt32(kVK_LeftArrow),
        modifiers: UInt32(controlKey | optionKey | cmdKey)
    )

    var displayString: String {
        var result = ""
        if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result + (displayKey ?? Self.defaultKeyName(for: keyCode))
    }

    func matches(_ other: KeyboardShortcut) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }

    static func defaultKeyName(for keyCode: UInt32) -> String {
        switch keyCode {
        case UInt32(kVK_LeftArrow): return "←"
        case UInt32(kVK_RightArrow): return "→"
        case UInt32(kVK_UpArrow): return "↑"
        case UInt32(kVK_DownArrow): return "↓"
        case UInt32(kVK_Return): return "↩"
        case UInt32(kVK_ANSI_KeypadEnter): return "⌤"
        case UInt32(kVK_Space): return "Space"
        case UInt32(kVK_Tab): return "⇥"
        case UInt32(kVK_Delete): return "⌫"
        case UInt32(kVK_ForwardDelete): return "⌦"
        case UInt32(kVK_Escape): return "Esc"
        case UInt32(kVK_Home): return "Home"
        case UInt32(kVK_End): return "End"
        case UInt32(kVK_PageUp): return "Page Up"
        case UInt32(kVK_PageDown): return "Page Down"
        case UInt32(kVK_F1): return "F1"
        case UInt32(kVK_F2): return "F2"
        case UInt32(kVK_F3): return "F3"
        case UInt32(kVK_F4): return "F4"
        case UInt32(kVK_F5): return "F5"
        case UInt32(kVK_F6): return "F6"
        case UInt32(kVK_F7): return "F7"
        case UInt32(kVK_F8): return "F8"
        case UInt32(kVK_F9): return "F9"
        case UInt32(kVK_F10): return "F10"
        case UInt32(kVK_F11): return "F11"
        case UInt32(kVK_F12): return "F12"
        case UInt32(kVK_F13): return "F13"
        case UInt32(kVK_F14): return "F14"
        case UInt32(kVK_F15): return "F15"
        case UInt32(kVK_F16): return "F16"
        case UInt32(kVK_F17): return "F17"
        case UInt32(kVK_F18): return "F18"
        case UInt32(kVK_F19): return "F19"
        case UInt32(kVK_F20): return "F20"
        default: return "Key \(keyCode)"
        }
    }
}

struct StageGroup {
    let windowIDs: [CGWindowID]
    let sidebarFrame: CGRect?

    var key: String {
        StageOrder.key(forWindowIDs: windowIDs)
    }
}

struct WindowRecord {
    let id: CGWindowID
    let pid: pid_t
    let title: String
    let frame: CGRect
    let layer: Int
}

struct StageSnapshot {
    let sidebarGroups: [StageGroup]
    let currentGroup: StageGroup
    let allGroups: [StageGroup]
    let windowsByID: [CGWindowID: WindowRecord]
}

enum StageCycleError: LocalizedError {
    case noWindowManager
    case noStageButtons
    case noCurrentStage
    case noTargetWindow
    case discoveryInProgress
    case activationUnconfirmed(String)
    case accessibilityPermission
    case discoveryTimedOut(Int)
    case accessibilityTimeout(String)

    var errorDescription: String? {
        switch self {
        case .noWindowManager:
            return "The WindowManager process was not found. Make sure Stage Manager is enabled."
        case .noStageButtons:
            return "No Stage Manager groups were found. Make sure Show Recent Apps is enabled and the strip is available."
        case .noCurrentStage:
            return "Could not identify the current stage from visible application windows."
        case .noTargetWindow:
            return "Could not find an accessible window in the target stage."
        case .discoveryInProgress:
            return "StageCycle is still discovering Stage Manager groups. Try again in a moment."
        case .activationUnconfirmed(let details):
            return "Stage Manager did not confirm the switch. \(details)"
        case .accessibilityPermission:
            return "Accessibility permission is required. Allow StageCycle in System Settings → Privacy & Security → Device Control and Data Access."
        case .discoveryTimedOut(let visited):
            return "Stage Manager discovery exceeded its time budget after visiting \(visited) Accessibility elements. Check whether WindowManager is responsive and inspect the diagnostic log."
        case .accessibilityTimeout(let element):
            return "Could not configure a bounded Accessibility timeout for \(element). No further Accessibility requests were sent to that element."
        }
    }
}

extension StageDirection {
    var hotKeyID: UInt32 {
        switch self {
        case .next: return nextHotKeyID
        case .previous: return previousHotKeyID
        }
    }

    var actionName: String {
        switch self {
        case .next: return "next"
        case .previous: return "previous"
        }
    }

    var successMessage: String {
        switch self {
        case .next: return "Switched to next stage."
        case .previous: return "Switched to previous stage."
        }
    }
}


extension Notification.Name {
    static let stageCycleActivationIssue = Notification.Name("info.ed.stagecycle.activationIssue")
}
