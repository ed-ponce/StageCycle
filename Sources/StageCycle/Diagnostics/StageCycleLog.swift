import Foundation

/// Writes diagnostics off the hotkey and activation queues.
enum StageCycleLog {
    private static let queue = DispatchQueue(label: "info.ed.stagecycle.diagnostics", qos: .utility)
    private static let maximumFileSize = 1_048_576
    private static let retainedRotations = 3
    // Accessed only on the serial diagnostics queue.
    private static let timestampFormatter = ISO8601DateFormatter()

    static var fileURL: URL {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        return library.appendingPathComponent("Logs/StageCycle.log")
    }

    static func write(_ message: String) {
        queue.async {
            do {
                let url = fileURL
                let directory = url.deletingLastPathComponent()
                try FileManager.default.createDirectory(
                    at: directory,
                    withIntermediateDirectories: true
                )
                try rotateIfNeeded(at: url)

                let timestamp = timestampFormatter.string(from: Date())
                let data = Data("\(timestamp)  \(message)\n".utf8)
                if FileManager.default.fileExists(atPath: url.path) {
                    let handle = try FileHandle(forWritingTo: url)
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: data)
                } else {
                    try data.write(to: url, options: .atomic)
                }
            } catch {
                NSLog("StageCycle log error: %@", error.localizedDescription)
            }
        }
    }

    /// Wait until all previously enqueued writes have completed.
    static func flush() {
        queue.sync {}
    }

    private static func rotateIfNeeded(at url: URL) throws {
        guard
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
            let size = (attributes[.size] as? NSNumber)?.intValue,
            size >= maximumFileSize
        else { return }

        let manager = FileManager.default
        for index in stride(from: retainedRotations - 1, through: 1, by: -1) {
            let source = URL(fileURLWithPath: url.path + ".\(index)")
            let destination = URL(fileURLWithPath: url.path + ".\(index + 1)")
            if manager.fileExists(atPath: destination.path) {
                try manager.removeItem(at: destination)
            }
            if manager.fileExists(atPath: source.path) {
                try manager.moveItem(at: source, to: destination)
            }
        }

        let firstRotation = URL(fileURLWithPath: url.path + ".1")
        if manager.fileExists(atPath: firstRotation.path) {
            try manager.removeItem(at: firstRotation)
        }
        if manager.fileExists(atPath: url.path) {
            try manager.moveItem(at: url, to: firstRotation)
        }
    }
}
