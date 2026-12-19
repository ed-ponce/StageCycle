import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

// Private AppKit/Accessibility bridge used by several macOS window managers.
// Stage Manager exposes CGWindowIDs in AXWindowsIDs, while applications expose
// AXUIElement windows. This function maps an AX window back to its CGWindowID.
// It is resolved dynamically so the app can still run if Apple removes it.
typealias AXWindowIDLookup = @convention(c) (
    AXUIElement,
    UnsafeMutablePointer<CGWindowID>
) -> AXError

let stageCycleAXMessagingTimeout: Float = 0.5

/// Apply a per-element timeout so an unresponsive target application cannot
/// hold a StageCycle worker indefinitely. The value is intentionally scoped to
/// the specific Accessibility object rather than changing the process-wide AX
/// timeout for unrelated clients.
@discardableResult
func configureAXMessagingTimeout(
    _ element: AXUIElement,
    seconds: Float = stageCycleAXMessagingTimeout
) -> AXError {
    AXUIElementSetMessagingTimeout(element, seconds)
}

let axWindowIDLookup: AXWindowIDLookup? = {
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else {
        return nil
    }
    return unsafeBitCast(symbol, to: AXWindowIDLookup.self)
}()

func cgWindowID(for element: AXUIElement) -> CGWindowID? {
    guard let lookup = axWindowIDLookup else { return nil }
    var windowID: CGWindowID = 0
    guard lookup(element, &windowID) == .success, windowID != 0 else {
        return nil
    }
    return windowID
}

func copyAXValue(_ element: AXUIElement, _ attribute: String) -> Any? {
    guard configureAXMessagingTimeout(element) == .success else { return nil }
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
        return nil
    }
    return value
}

func axString(_ element: AXUIElement, _ attribute: String) -> String? {
    copyAXValue(element, attribute) as? String
}

func axRect(_ element: AXUIElement) -> CGRect? {
    guard
        let positionRef = copyAXValue(element, kAXPositionAttribute as String),
        let sizeRef = copyAXValue(element, kAXSizeAttribute as String),
        CFGetTypeID(positionRef as CFTypeRef) == AXValueGetTypeID(),
        CFGetTypeID(sizeRef as CFTypeRef) == AXValueGetTypeID()
    else {
        return nil
    }

    let positionValue = positionRef as! AXValue
    let sizeValue = sizeRef as! AXValue

    var position = CGPoint.zero
    var size = CGSize.zero

    guard
        AXValueGetValue(positionValue, .cgPoint, &position),
        AXValueGetValue(sizeValue, .cgSize, &size)
    else {
        return nil
    }

    return CGRect(origin: position, size: size)
}

func axChildren(_ element: AXUIElement) -> [AXUIElement] {
    copyAXValue(element, kAXChildrenAttribute as String) as? [AXUIElement] ?? []
}

func axAttributeNames(_ element: AXUIElement) -> [String] {
    guard configureAXMessagingTimeout(element) == .success else { return [] }
    var names: CFArray?
    guard AXUIElementCopyAttributeNames(element, &names) == .success else {
        return []
    }
    return names as? [String] ?? []
}

func numericWindowIDs(_ value: Any?) -> [CGWindowID] {
    let numbers: [NSNumber]

    if let value = value as? [NSNumber] {
        numbers = value
    } else if let value = value as? NSArray {
        numbers = value.compactMap { $0 as? NSNumber }
    } else {
        return []
    }

    return Array(Set(numbers.map { $0.uint32Value })).sorted()
}
