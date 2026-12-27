@testable import DiscountReminderCore
import Foundation
import XCTest

final class AppDataPathsTests: XCTestCase {
    private func makeTempRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("WishPalMigrationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    func testFreshInstallCreatesWishPalOnly() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let resolved = AppDataPaths.ensureInitialized(appSupportRoot: root)
        let wishPalDir = root.appendingPathComponent("WishPal", isDirectory: true)
        let legacyDir = root.appendingPathComponent("DiscountReminder", isDirectory: true)

        XCTAssertEqual(resolved.standardizedFileURL.path, wishPalDir.standardizedFileURL.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: wishPalDir.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyDir.path))
    }

    func testLegacyMigrationCopiesWalAndConfigAndRemovesLegacyFolder() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let legacyDir = root.appendingPathComponent("DiscountReminder", isDirectory: true)
        let legacyLogs = legacyDir.appendingPathComponent("logs", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyLogs, withIntermediateDirectories: true)

        let legacyDb = legacyDir.appendingPathComponent("prices.db")
        do {
            let repo = try DiscountRepository(databasePath: legacyDb.path)
            _ = try repo.insertItem(TrackedItem(
                shopId: "amazon.de",
                externalId: "MIG1",
                url: "https://www.amazon.de/dp/MIG1",
                title: "Migrated Item",
                currentPriceCents: 19900
            ))
        }

        try "{\"enabled\":true}".write(
            to: legacyDir.appendingPathComponent("affiliate.json"),
            atomically: true,
            encoding: .utf8
        )
        try "hello log".write(
            to: legacyLogs.appendingPathComponent("app.log"),
            atomically: true,
            encoding: .utf8
        )

        let resolved = AppDataPaths.ensureInitialized(appSupportRoot: root)
        let targetDir = root.appendingPathComponent("WishPal", isDirectory: true)

        XCTAssertEqual(resolved.standardizedFileURL.path, targetDir.standardizedFileURL.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyDir.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: targetDir.appendingPathComponent("affiliate.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: targetDir.appendingPathComponent("logs/app.log").path))

        let migratedRepo = try DiscountRepository(databasePath: targetDir.appendingPathComponent("prices.db").path)
        let items = try migratedRepo.getAllItems()
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.title, "Migrated Item")
    }

    func testAlreadyMigratedPreservesTargetDBAndCopiesMissingConfig() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let legacyDir = root.appendingPathComponent("DiscountReminder", isDirectory: true)
        let targetDir = root.appendingPathComponent("WishPal", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        do {
            let legacyRepo = try DiscountRepository(databasePath: legacyDir.appendingPathComponent("prices.db").path)
            _ = try legacyRepo.insertItem(TrackedItem(
                shopId: "amazon.de",
                externalId: "OLD1",
                url: "https://www.amazon.de/dp/OLD1",
                title: "Legacy Item",
                currentPriceCents: 10000
            ))
        }

        do {
            let targetRepo = try DiscountRepository(databasePath: targetDir.appendingPathComponent("prices.db").path)
            _ = try targetRepo.insertItem(TrackedItem(
                shopId: "amazon.de",
                externalId: "NEW1",
                url: "https://www.amazon.de/dp/NEW1",
                title: "WishPal Target Item",
                currentPriceCents: 25000
            ))
        }

        try "{\"legacy\":true}".write(
            to: legacyDir.appendingPathComponent("feeds.json"),
            atomically: true,
            encoding: .utf8
        )

        let resolved = AppDataPaths.ensureInitialized(appSupportRoot: root)
        XCTAssertEqual(resolved.standardizedFileURL.path, targetDir.standardizedFileURL.path)
        // Legacy dir must stay untouched because both DBs already existed
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacyDir.path))
        // Missing config file still copied best-effort
        XCTAssertTrue(FileManager.default.fileExists(atPath: targetDir.appendingPathComponent("feeds.json").path))

        let verifyRepo = try DiscountRepository(databasePath: targetDir.appendingPathComponent("prices.db").path)
        let items = try verifyRepo.getAllItems()
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.title, "WishPal Target Item")
    }

    func testCorruptLegacyDBFallsBackSafelyToLegacyFolder() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let legacyDir = root.appendingPathComponent("DiscountReminder", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)

        let corruptBytes = Data("NOT A VALID SQLITE DATABASE FILE!!!".utf8)
        let legacyDb = legacyDir.appendingPathComponent("prices.db")
        try corruptBytes.write(to: legacyDb)

        let resolved = AppDataPaths.ensureInitialized(appSupportRoot: root)
        let targetDb = root.appendingPathComponent("WishPal/prices.db")

        XCTAssertEqual(resolved.standardizedFileURL.path, legacyDir.standardizedFileURL.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacyDb.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: targetDb.path))
    }
}
