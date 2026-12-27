@testable import DiscountReminderCore
import XCTest

final class DiscountRepositoryTests: XCTestCase {
    func testItemCrudAndHistoryUpsert() throws {
        let repo = try DiscountRepository(databasePath: ":memory:")
        let item = TrackedItem(
            shopId: "amazon.de",
            externalId: "B09XS7JWHH",
            url: "https://www.amazon.de/dp/B09XS7JWHH",
            title: "Sony WH-1000XM5",
            currency: "EUR",
            currentPriceCents: 29900,
            lowestPriceCents: 29900,
            category: .audio
        )
        let id = try repo.insertItem(item)
        XCTAssertGreaterThan(id, 0)

        let fetched = try repo.getItemById(id)
        XCTAssertEqual(fetched?.title, "Sony WH-1000XM5")
        XCTAssertEqual(fetched?.category, .audio)

        try repo.upsertDailyPrice(itemId: id, recordedDate: "2026-12-10", priceCents: 31900, originalPriceCents: 34900, recordedUtc: Date())
        try repo.upsertDailyPrice(itemId: id, recordedDate: "2026-12-10", priceCents: 29900, originalPriceCents: 34900, recordedUtc: Date())
        let history = try repo.getPriceHistory(itemId: id)
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history[0].priceCents, 29900)

        try repo.setItemFavorite(id: id, isFavorite: true)
        try repo.setItemPriority(id: id, priority: 4)
        try repo.setItemNotes(id: id, notes: "Black Friday candidate")
        let updated = try repo.getItemById(id)
        XCTAssertEqual(updated?.isFavorite, true)
        XCTAssertEqual(updated?.priority, 4)
        XCTAssertEqual(updated?.notes, "Black Friday candidate")

        try repo.deleteItem(id: id)
        XCTAssertNil(try repo.getItemById(id))
        XCTAssertTrue(try repo.getPriceHistory(itemId: id).isEmpty)
    }

    func testGroupsMembershipsAndSettingsRoundTrip() throws {
        let repo = try DiscountRepository(databasePath: ":memory:")
        let itemId = try repo.insertItem(TrackedItem(
            shopId: "amazon.de",
            externalId: "TEST1",
            url: "https://www.amazon.de/dp/TEST1",
            title: "Ski Helmet",
            currentPriceCents: 12000
        ))
        let group = try repo.createGroup(name: "Ski Gear", colorHex: "#30D158", excludeFromTotal: true)
        try repo.setItemGroupMembership(itemId: itemId, groupId: group.id, isMember: true)

        let memberships = try repo.getAllGroupMemberships()
        XCTAssertEqual(memberships[itemId]?.contains(group.id), true)

        var settings = try repo.getSettings()
        XCTAssertEqual(settings.accentPalette, .emeraldTeal)
        settings.checkIntervalHours = 12
        settings.theme = .dark
        settings.historicalLowOnly = true
        settings.displayCurrency = "USD"
        settings.minDropPercent = 10
        settings.viewLayout = .standard
        settings.accentPalette = .sunsetCoral
        try repo.saveSettings(settings)

        let reloaded = try repo.getSettings()
        XCTAssertEqual(reloaded.checkIntervalHours, 12)
        XCTAssertEqual(reloaded.theme, .dark)
        XCTAssertTrue(reloaded.historicalLowOnly)
        XCTAssertEqual(reloaded.displayCurrency, "USD")
        XCTAssertEqual(reloaded.minDropPercent, 10)
        XCTAssertEqual(reloaded.viewLayout, .standard)
        XCTAssertEqual(reloaded.accentPalette, .sunsetCoral)

        try repo.saveAccentPalette(.electricViolet)
        XCTAssertEqual(try repo.getSettings().accentPalette, .electricViolet)
    }

    func testAccentPalettePersistenceAndParsing() throws {
        XCTAssertEqual(AccentPalette.allCases.count, 8)
        XCTAssertEqual(AccentPalette.parse(nil), .emeraldTeal)
        XCTAssertEqual(AccentPalette.parse("unknown"), .emeraldTeal)
        XCTAssertEqual(AccentPalette.parse("obsidianemerald"), .obsidianEmerald)
        XCTAssertEqual(AccentPalette.parse("MONO_LIGHT"), .emeraldTeal)
        XCTAssertEqual(AccentPalette.parse("monolight"), .monoLight)

        let repo = try DiscountRepository(databasePath: ":memory:")
        XCTAssertEqual(try repo.getSettings().accentPalette, .emeraldTeal)

        for palette in AccentPalette.allCases {
            try repo.saveAccentPalette(palette)
            XCTAssertEqual(try repo.getSettings().accentPalette, palette)
        }
    }

    func testNotificationsAndSources() throws {
        let repo = try DiscountRepository(databasePath: ":memory:")
        let itemId = try repo.insertItem(TrackedItem(
            shopId: "amazon.de",
            externalId: "SRC1",
            url: "https://www.amazon.de/dp/SRC1",
            title: "Monitor",
            currentPriceCents: 45000
        ))
        let nid = try repo.insertNotification(
            itemId: itemId,
            kind: .historicalLow,
            oldPriceCents: 50000,
            newPriceCents: 45000,
            discountPercent: 10,
            createdUtc: Date()
        )
        XCTAssertEqual(try repo.getUnreadNotificationCount(), 1)
        try repo.markNotificationRead(id: nid)
        XCTAssertEqual(try repo.getUnreadNotificationCount(), 0)

        let src = try repo.addOrUpdateItemSource(
            itemId: itemId,
            sourceName: "Mimovrste",
            url: "https://www.mimovrste.com/monitor",
            colorHex: "#30D158",
            currency: "EUR",
            currentPriceCents: 43900,
            checkedUtc: Date()
        )
        try repo.upsertSourceDailyPrice(sourceId: src.id, recordedDate: "2026-12-18", priceCents: 43900, recordedUtc: Date())
        XCTAssertEqual(try repo.getItemSources(itemId: itemId).count, 1)
        XCTAssertEqual(try repo.getSourcePriceHistory(sourceId: src.id).count, 1)
    }

    func testTargetPriceAlertPersistenceAndCascadeDelete() throws {
        let repo = try DiscountRepository(databasePath: ":memory:")
        let group = try repo.createGroup(name: "Audio Deals", colorHex: "#30D158", excludeFromTotal: false)
        let itemId = try repo.insertItem(TrackedItem(
            shopId: "amazon.de",
            externalId: "DEL1",
            url: "https://www.amazon.de/dp/DEL1",
            title: "Headphones",
            currentPriceCents: 29900,
            groupId: group.id
        ))
        try repo.setItemGroupMembership(itemId: itemId, groupId: group.id, isMember: true)
        try repo.upsertDailyPrice(itemId: itemId, recordedDate: "2026-12-19", priceCents: 29900, originalPriceCents: nil, recordedUtc: Date())
        _ = try repo.insertNotification(
            itemId: itemId,
            kind: .priceDrop,
            oldPriceCents: 31900,
            newPriceCents: 29900,
            discountPercent: 6,
            createdUtc: Date()
        )
        let src = try repo.addOrUpdateItemSource(
            itemId: itemId,
            sourceName: "BigBang",
            url: "https://www.bigbang.si/headphones",
            colorHex: "#0A84FF",
            currency: "EUR",
            currentPriceCents: 28900,
            checkedUtc: Date()
        )
        try repo.upsertSourceDailyPrice(sourceId: src.id, recordedDate: "2026-12-19", priceCents: 28900, recordedUtc: Date())

        // Set, update, and clear target alert
        try repo.setItemTargetPrice(id: itemId, targetPriceCents: 24999)
        XCTAssertEqual(try repo.getItemById(itemId)?.targetPriceCents, 24999)
        try repo.setItemTargetPrice(id: itemId, targetPriceCents: 19900)
        XCTAssertEqual(try repo.getItemById(itemId)?.targetPriceCents, 19900)
        try repo.setItemTargetPrice(id: itemId, targetPriceCents: nil)
        XCTAssertNil(try repo.getItemById(itemId)?.targetPriceCents)

        // Delete group clears legacy tracked_items.group_id and membership
        try repo.deleteGroup(id: group.id)
        XCTAssertNil(try repo.getItemById(itemId)?.groupId)
        XCTAssertTrue((try repo.getAllGroupMemberships()[itemId] ?? []).isEmpty)

        // Delete item cascades cleanly across all child tables
        try repo.deleteItem(id: itemId)
        XCTAssertNil(try repo.getItemById(itemId))
        XCTAssertTrue(try repo.getPriceHistory(itemId: itemId).isEmpty)
        XCTAssertTrue(try repo.getItemSources(itemId: itemId).isEmpty)
        XCTAssertTrue(try repo.getSourcePriceHistory(sourceId: src.id).isEmpty)
        XCTAssertEqual(try repo.getUnreadNotificationCount(), 0)
    }

    func testSaveSettingsPersistsSearchVerifiedStoresOnly() throws {
        let repo = try DiscountRepository(databasePath: ":memory:")
        let defaults = try repo.getSettings()
        XCTAssertFalse(defaults.searchVerifiedStoresOnly)

        var updated = defaults
        updated.searchVerifiedStoresOnly = true
        try repo.saveSettings(updated)

        let reloaded = try repo.getSettings()
        XCTAssertTrue(reloaded.searchVerifiedStoresOnly)

        var revertedSettings = reloaded
        revertedSettings.searchVerifiedStoresOnly = false
        try repo.saveSettings(revertedSettings)

        let reverted = try repo.getSettings()
        XCTAssertFalse(reverted.searchVerifiedStoresOnly)
    }

    func testSourcePaletteAvoidsGreenAndPicksUnusedColor() {
        XCTAssertFalse(TrackedItemSource.sourcePaletteHexes.contains("#30D158"))
        XCTAssertEqual(TrackedItemSource.nextColorHex(excluding: []), "#BF5AF2")
        XCTAssertEqual(TrackedItemSource.nextColorHex(excluding: ["#BF5AF2"]), "#FF375F")
        XCTAssertEqual(TrackedItemSource.nextColorHex(excluding: ["#FF375F"]), "#BF5AF2")

        let legacyGreen = TrackedItemSource(
            id: 1,
            itemId: 1,
            sourceName: "SportOkay.com",
            url: "https://www.sportokay.com/item",
            colorHex: "#30D158",
            currency: "EUR",
            currentPriceCents: 41799
        )
        let remapped = legacyGreen.displayColorHex(primaryHex: "#10B981")
        XCTAssertNotEqual(remapped.uppercased(), "#30D158")
        XCTAssertNotEqual(remapped.uppercased(), "#10B981")

        let primaryCollision = TrackedItemSource(
            id: 2,
            itemId: 1,
            sourceName: "OtherShop",
            url: "https://example.com/item",
            colorHex: "#BF5AF2",
            currency: "EUR",
            currentPriceCents: 39900
        )
        XCTAssertNotEqual(primaryCollision.displayColorHex(primaryHex: "#BF5AF2").uppercased(), "#BF5AF2")
    }

    func testSaveOrderPersistsCustomItemAndGroupOrdering() throws {
        let repo = try DiscountRepository(databasePath: ":memory:")
        let idA = try repo.insertItem(TrackedItem(
            shopId: "amazon.de",
            externalId: "ORD1",
            url: "https://www.amazon.de/dp/ORD1",
            title: "Item A",
            currentPriceCents: 10000
        ))
        let idB = try repo.insertItem(TrackedItem(
            shopId: "amazon.de",
            externalId: "ORD2",
            url: "https://www.amazon.de/dp/ORD2",
            title: "Item B",
            currentPriceCents: 20000
        ))
        let idC = try repo.insertItem(TrackedItem(
            shopId: "amazon.de",
            externalId: "ORD3",
            url: "https://www.amazon.de/dp/ORD3",
            title: "Item C",
            currentPriceCents: 30000
        ))

        try repo.saveItemsOrder([idC, idA, idB])
        let itemsById = Dictionary(uniqueKeysWithValues: try repo.getAllItems().map { ($0.id, $0) })
        XCTAssertEqual(itemsById[idC]?.sortOrder, 0)
        XCTAssertEqual(itemsById[idA]?.sortOrder, 1)
        XCTAssertEqual(itemsById[idB]?.sortOrder, 2)

        let g1 = try repo.createGroup(name: "Alpha", colorHex: "#30D158", excludeFromTotal: false)
        let g2 = try repo.createGroup(name: "Beta", colorHex: "#0A84FF", excludeFromTotal: false)
        let g3 = try repo.createGroup(name: "Gamma", colorHex: "#FF9F0A", excludeFromTotal: false)
        XCTAssertEqual(try repo.getAllGroups().map(\.name), ["Alpha", "Beta", "Gamma"])

        try repo.saveGroupsOrder([g3.id, g1.id, g2.id])
        XCTAssertEqual(try repo.getAllGroups().map(\.name), ["Gamma", "Alpha", "Beta"])

        try repo.setGroupColor(id: g1.id, colorHex: "#BF5AF2")
        try repo.setGroupExcludeFromTotal(id: g1.id, excludeFromTotal: true)
        let updatedG1 = try repo.getAllGroups().first(where: { $0.id == g1.id })
        XCTAssertEqual(updatedG1?.colorHex, "#BF5AF2")
        XCTAssertEqual(updatedG1?.excludeFromTotal, true)

        XCTAssertEqual(WishlistSortOption.parse("Custom"), .custom)
        XCTAssertEqual(WishlistSortOption.custom.displayName, "Custom Order")
    }

    func testReentrantPerformTransactionAndRollback() throws {
        let repo = try DiscountRepository(databasePath: ":memory:")
        let (idA, idB): (Int64, Int64) = try repo.performTransaction {
            let a = try repo.insertItem(TrackedItem(
                shopId: "amazon.de",
                externalId: "TX1",
                url: "https://www.amazon.de/dp/TX1",
                title: "Nested A",
                currentPriceCents: 1000
            ))
            let b = try repo.insertItem(TrackedItem(
                shopId: "amazon.de",
                externalId: "TX2",
                url: "https://www.amazon.de/dp/TX2",
                title: "Nested B",
                currentPriceCents: 2000
            ))
            // saveItemsOrder opens an inner withTransaction; must work re-entrantly without SQLite error
            try repo.saveItemsOrder([b, a])
            return (a, b)
        }

        let items = try repo.getAllItems()
        XCTAssertEqual(items.count, 2)
        let byId = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        XCTAssertEqual(byId[idB]?.sortOrder, 0)
        XCTAssertEqual(byId[idA]?.sortOrder, 1)

        struct SimulatedFailure: Error {}
        XCTAssertThrowsError(try repo.performTransaction {
            _ = try repo.insertItem(TrackedItem(
                shopId: "amazon.de",
                externalId: "TX3",
                url: "https://www.amazon.de/dp/TX3",
                title: "Should Roll Back",
                currentPriceCents: 3000
            ))
            throw SimulatedFailure()
        })

        // Rolled back item must not persist
        XCTAssertEqual(try repo.getAllItems().count, 2)
    }

    func testBatchGetSourcePriceHistoryMap() throws {
        let repo = try DiscountRepository(databasePath: ":memory:")
        let itemId = try repo.insertItem(TrackedItem(
            shopId: "amazon.de",
            externalId: "SRC1",
            url: "https://www.amazon.de/dp/SRC1",
            title: "Headphones",
            currentPriceCents: 19900
        ))
        let now = Date()
        let s1 = try repo.addOrUpdateItemSource(
            itemId: itemId,
            sourceName: "Store A",
            url: "https://store-a.example/p/1",
            colorHex: "#0A84FF",
            currency: "EUR",
            currentPriceCents: 18900,
            checkedUtc: now
        )
        let s2 = try repo.addOrUpdateItemSource(
            itemId: itemId,
            sourceName: "Store B",
            url: "https://store-b.example/p/1",
            colorHex: "#30D158",
            currency: "EUR",
            currentPriceCents: 20500,
            checkedUtc: now
        )
        let s3 = try repo.addOrUpdateItemSource(
            itemId: itemId,
            sourceName: "Store Empty",
            url: "https://store-c.example/p/1",
            colorHex: "#FF9F0A",
            currency: "EUR",
            currentPriceCents: nil,
            checkedUtc: now
        )

        try repo.upsertSourceDailyPrice(sourceId: s1.id, recordedDate: "2026-12-01", priceCents: 19500, recordedUtc: now)
        try repo.upsertSourceDailyPrice(sourceId: s1.id, recordedDate: "2026-12-02", priceCents: 18900, recordedUtc: now)
        try repo.upsertSourceDailyPrice(sourceId: s2.id, recordedDate: "2026-12-02", priceCents: 20500, recordedUtc: now)

        let batchMap = try repo.getSourcePriceHistoryMap(for: [s1.id, s2.id, s3.id])
        XCTAssertEqual(batchMap[s1.id]?.map(\.priceCents), [19500, 18900])
        XCTAssertEqual(batchMap[s2.id]?.map(\.priceCents), [20500])
        XCTAssertEqual(batchMap[s3.id]?.isEmpty, true)
        XCTAssertEqual(try repo.getSourcePriceHistoryMap(for: []).isEmpty, true)
    }

    func testCachedDateAndCurrencyFormattersAccuracy() {
        let d1 = DateFormatting.dateOnly(from: "2026-12-27")
        let d2 = DateFormatting.dateOnly(from: "2026-12-27")
        XCTAssertNotNil(d1)
        XCTAssertEqual(d1, d2)
        XCTAssertNil(DateFormatting.dateOnly(from: ""))
        XCTAssertNil(DateFormatting.dateOnly(from: "not-a-date"))

        XCTAssertEqual(CurrencyFormatter.formatCents(nil, currency: "EUR"), "—")
        XCTAssertTrue(CurrencyFormatter.formatCents(12345, currency: "USD").contains("123.45"))
        XCTAssertTrue(CurrencyFormatter.formatCents(12345, currency: "GBP").contains("123.45"))
        XCTAssertTrue(CurrencyFormatter.formatCents(12345, currency: "EUR").contains("123,45"))
        XCTAssertTrue(CurrencyFormatter.formatCents(12345, currency: "JPY").hasPrefix("¥"))
        XCTAssertEqual(CurrencyFormatter.formatCents(12345, currency: "CAD"), "CA$123.45")
    }
}
