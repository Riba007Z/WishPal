import Foundation

public enum AppLogger {
    private static let logQueue = DispatchQueue(label: "com.wishpal.logger", qos: .utility)
    private static let maxLogBytes: UInt64 = 1_000_000

    private final class State: @unchecked Sendable {
        var didCreateDir = false
        var writesSinceRotationCheck = 0
        let timestampFormatter: DateFormatter = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd HH:mm:ss"
            return f
        }()
    }

    private static let state = State()

    public static var logsDirectoryURL: URL {
        AppDataPaths.logsDirectoryURL
    }

    public static var logFileURL: URL {
        logsDirectoryURL.appendingPathComponent("app.log")
    }

    public static func info(_ message: String) {
        enqueue(level: "INFO", message: message)
    }

    public static func error(_ message: String) {
        enqueue(level: "ERROR", message: message)
    }

    private static func enqueue(level: String, message: String) {
        let now = Date()
        logQueue.async {
            writeOnQueue(level: level, message: message, timestampDate: now)
        }
    }

    private static func writeOnQueue(level: String, message: String, timestampDate: Date) {
        let fm = FileManager.default
        let dirURL = logsDirectoryURL
        let fileURL = logFileURL

        do {
            if !state.didCreateDir {
                try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
                state.didCreateDir = true
            }

            state.writesSinceRotationCheck += 1
            if state.writesSinceRotationCheck == 1 || state.writesSinceRotationCheck >= 64 {
                state.writesSinceRotationCheck = 0
                if fm.fileExists(atPath: fileURL.path),
                   let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
                   let size = attrs[.size] as? UInt64,
                   size > maxLogBytes {
                    let prevURL = dirURL.appendingPathComponent("app.prev.log")
                    if fm.fileExists(atPath: prevURL.path) {
                        try fm.removeItem(at: prevURL)
                    }
                    try fm.moveItem(at: fileURL, to: prevURL)
                }
            }

            let timestamp = state.timestampFormatter.string(from: timestampDate)
            let line = "[\(timestamp)] [\(level)] \(message)\n"
            guard let data = line.data(using: .utf8) else { return }

            if fm.fileExists(atPath: fileURL.path) {
                let handle = try FileHandle(forWritingTo: fileURL)
                defer { _ = try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } else {
                try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
                try data.write(to: fileURL, options: .atomic)
            }
        } catch {
            state.didCreateDir = false
            // Never throw from logger
        }
    }
}
