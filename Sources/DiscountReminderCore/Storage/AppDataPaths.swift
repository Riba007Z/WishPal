import Foundation
import SQLite3

/// Centralizes WishPal's Application Support directory paths and safely migrates
/// legacy `DiscountReminder` data to `WishPal` on first launch after upgrade.
public enum AppDataPaths {
    public static let currentFolderName = "WishPal"
    public static let legacyFolderName = "DiscountReminder"

    private static let lock = NSLock()
    private static var cachedDataDirectoryURL: URL?

    private static let optionalConfigFiles: [String] = [
        "owner-preview.dat",
        "affiliates.json",
        "affiliate.json",
        "integrations.json",
        "feeds.json"
    ]

    /// Initializes and caches the resolved data directory URL.
    /// Pass a custom `appSupportRoot` in tests to run isolated without touching the global cache.
    @discardableResult
    public static func ensureInitialized(appSupportRoot: URL? = nil) -> URL {
        if let customRoot = appSupportRoot {
            return migrateAndResolve(appSupportRoot: customRoot)
        }

        lock.lock()
        defer { lock.unlock() }
        if let cached = cachedDataDirectoryURL {
            return cached
        }

        let defaultRoot = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        let resolved = migrateAndResolve(appSupportRoot: defaultRoot)
        cachedDataDirectoryURL = resolved
        return resolved
    }

    public static var dataDirectoryURL: URL {
        ensureInitialized()
    }

    public static var databaseURL: URL {
        dataDirectoryURL.appendingPathComponent("prices.db")
    }

    public static var logsDirectoryURL: URL {
        dataDirectoryURL.appendingPathComponent("logs", isDirectory: true)
    }

    public static var ownerPreviewCredentialURL: URL {
        dataDirectoryURL.appendingPathComponent("owner-preview.dat")
    }

    public static var affiliatesConfigURL: URL {
        dataDirectoryURL.appendingPathComponent("affiliate.json")
    }

    public static var feedsConfigURL: URL {
        dataDirectoryURL.appendingPathComponent("feeds.json")
    }

    private static func migrateAndResolve(appSupportRoot: URL) -> URL {
        let fm = FileManager.default
        let legacyDir = appSupportRoot.appendingPathComponent(legacyFolderName, isDirectory: true)
        let targetDir = appSupportRoot.appendingPathComponent(currentFolderName, isDirectory: true)

        var legacyIsDir: ObjCBool = false
        let legacyExists = fm.fileExists(atPath: legacyDir.path, isDirectory: &legacyIsDir) && legacyIsDir.boolValue

        // Fresh install fast path: never create legacy DiscountReminder folder
        if !legacyExists {
            try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            return targetDir
        }

        try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let legacyDb = legacyDir.appendingPathComponent("prices.db")
        let targetDb = targetDir.appendingPathComponent("prices.db")
        var migratedDb = false

        if fm.fileExists(atPath: legacyDb.path) && !fm.fileExists(atPath: targetDb.path) {
            let tmpDb = URL(fileURLWithPath: targetDb.path + ".migrating")
            let legacyWal = URL(fileURLWithPath: legacyDb.path + "-wal")
            let targetWal = URL(fileURLWithPath: targetDb.path + "-wal")
            let legacyShm = URL(fileURLWithPath: legacyDb.path + "-shm")
            let targetShm = URL(fileURLWithPath: targetDb.path + "-shm")

            do {
                if fm.fileExists(atPath: tmpDb.path) {
                    try fm.removeItem(at: tmpDb)
                }
                try fm.copyItem(at: legacyDb, to: tmpDb)

                let legacySize = (try fm.attributesOfItem(atPath: legacyDb.path)[.size] as? UInt64) ?? 0
                let tmpSize = (try fm.attributesOfItem(atPath: tmpDb.path)[.size] as? UInt64) ?? 0
                guard tmpSize == legacySize else {
                    throw NSError(
                        domain: "AppDataPaths",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Copied database size mismatch."]
                    )
                }

                if fm.fileExists(atPath: legacyWal.path) {
                    if fm.fileExists(atPath: targetWal.path) {
                        try fm.removeItem(at: targetWal)
                    }
                    try fm.copyItem(at: legacyWal, to: targetWal)
                }

                if fm.fileExists(atPath: legacyShm.path) {
                    if fm.fileExists(atPath: targetShm.path) {
                        try? fm.removeItem(at: targetShm)
                    }
                    try? fm.copyItem(at: legacyShm, to: targetShm)
                }

                try fm.moveItem(at: tmpDb, to: targetDb)

                guard validateSQLiteDatabase(at: targetDb.path) else {
                    throw NSError(
                        domain: "AppDataPaths",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "SQLite quick_check failed after migration."]
                    )
                }

                migratedDb = true
            } catch {
                try? fm.removeItem(at: tmpDb)
                try? fm.removeItem(at: targetDb)
                try? fm.removeItem(at: targetWal)
                try? fm.removeItem(at: targetShm)
                // Fall back safely to legacy folder so original user data remains completely untouched
                return legacyDir
            }
        }

        // Best-effort copy optional config files without overwriting existing WishPal files
        for fileName in optionalConfigFiles {
            copyIfMissing(sourceDir: legacyDir, targetDir: targetDir, fileName: fileName)
        }

        // Best-effort copy log files if legacy logs folder exists
        let legacyLogs = legacyDir.appendingPathComponent("logs", isDirectory: true)
        var legacyLogsIsDir: ObjCBool = false
        if fm.fileExists(atPath: legacyLogs.path, isDirectory: &legacyLogsIsDir), legacyLogsIsDir.boolValue {
            let targetLogs = targetDir.appendingPathComponent("logs", isDirectory: true)
            copyIfMissing(sourceDir: legacyLogs, targetDir: targetLogs, fileName: "app.log")
            copyIfMissing(sourceDir: legacyLogs, targetDir: targetLogs, fileName: "app.prev.log")
        }

        // Only remove legacy folder when DB was freshly migrated OR no legacy DB existed.
        // If both legacy and target DBs already existed, leave legacy untouched.
        if migratedDb || !fm.fileExists(atPath: legacyDb.path) {
            try? fm.removeItem(at: legacyDir)
        }

        return targetDir
    }

    private static func copyIfMissing(sourceDir: URL, targetDir: URL, fileName: String) {
        let fm = FileManager.default
        let sourceURL = sourceDir.appendingPathComponent(fileName)
        let targetURL = targetDir.appendingPathComponent(fileName)
        guard fm.fileExists(atPath: sourceURL.path), !fm.fileExists(atPath: targetURL.path) else {
            return
        }
        do {
            try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            try fm.copyItem(at: sourceURL, to: targetURL)
        } catch {
            // Best-effort optional config copy
        }
    }

    private static func validateSQLiteDatabase(at path: String) -> Bool {
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE, nil)
        defer {
            if let handle {
                sqlite3_close_v2(handle)
            }
        }
        guard rc == SQLITE_OK, let handle else { return false }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, "PRAGMA quick_check;", -1, &stmt, nil) == SQLITE_OK,
              let stmt else {
            return false
        }
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_step(stmt) == SQLITE_ROW,
              let cText = sqlite3_column_text(stmt, 0) else {
            return false
        }
        let result = String(cString: cText).trimmingCharacters(in: .whitespacesAndNewlines)
        return result.caseInsensitiveCompare("ok") == .orderedSame
    }
}
