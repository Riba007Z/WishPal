@testable import DiscountReminderCore
import Foundation
import XCTest

private final class SpyNotifier: DealNotifier, @unchecked Sendable {
    var received: [(itemId: Int64, kind: DealNotificationKind, oldPrice: Int, newPrice: Int)] = []
    func notify(item: TrackedItem, kind: DealNotificationKind, oldPriceCents: Int, newPriceCents: Int, discountPercent: Int?) {
        received.append((item.id, kind, oldPriceCents, newPriceCents))
    }
}

private final class StubShopProvider: ShopProvider, @unchecked Sendable {
    private let lock = NSLock()
    private let handler: @Sendable (URL) -> ProductFetchResult
    private var calls: [URL] = []

    init(handler: @escaping @Sendable (URL) -> ProductFetchResult) {
        self.handler = handler
    }

    var shopId: String { "stub" }
    var displayName: String { "Stub Shop" }

    var requestedURLs: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }

    func getStoreId(for url: URL) -> String { url.host?.lowercased() ?? "stub" }
    func canHandle(url: URL) -> Bool { true }
    func extractExternalId(from url: URL) -> String? { url.lastPathComponent }
    func buildCanonicalURL(resolvedURL: URL, externalId: String) -> String { resolvedURL.absoluteString }

    func fetchProduct(url: URL) async -> ProductFetchResult {
        lock.lock()
        calls.append(url)
        lock.unlock()
        return handler(url)
    }

    func parseHTML(_ html: String, pageURL: URL) -> ProductFetchResult {
        .failure(.networkOrParseError, "Not implemented")
    }
}

private final class StubBrowserFallback: BrowserFallbackFetcher, @unchecked Sendable {
    private let lock = NSLock()
    private let handler: @Sendable (URL) -> ProductFetchResult?
    private var calls: [URL] = []

    init(handler: @escaping @Sendable (URL) -> ProductFetchResult?) {
        self.handler = handler
    }

    var requestedURLs: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }

    func fetchViaHiddenBrowser(url: URL) async -> ProductFetchResult? {
        lock.lock()
        calls.append(url)
        lock.unlock()
        return handler(url)
    }
}

final class PriceCheckAndStatsTests: XCTestCase {
    func testAlertEvaluationTargetHitHistoricalLowAndMute() throws {
        let repo = try DiscountRepository(databasePath: ":memory:")
        let notifier = SpyNotifier()
        let service = PriceCheckService(repo: repo, shops: ShopRegistry.makeDefault(), notifier: notifier)

        let id = try repo.insertItem(TrackedItem(
            shopId: "amazon.de",
            externalId: "ALERT1",
            url: "https://www.amazon.de/dp/ALERT1",
            title: "Headphones",
            currentPriceCents: 30000,
            lowestPriceCents: 28000,
            targetPriceCents: 25000
        ))
        let item = try XCTUnwrap(repo.getItemById(id))

        // Historical low (below 280, above target 250)
        let r1 = service.applyFetchedResult(
            to: item,
            fetched: .success(title: "Headphones", currentPriceCents: 26500, currency: "EUR")
        )
        XCTAssertEqual(r1.triggeredAlert, .historicalLow)

        // Target hit (at or below 250)
        let item2 = try XCTUnwrap(repo.getItemById(id))
        let r2 = service.applyFetchedResult(
            to: item2,
            fetched: .success(title: "Headphones", currentPriceCents: 24900, currency: "EUR")
        )
        XCTAssertEqual(r2.triggeredAlert, .targetHit)

        // Duplicate same price does not re-notify
        let item3 = try XCTUnwrap(repo.getItemById(id))
        let r3 = service.applyFetchedResult(
            to: item3,
            fetched: .success(title: "Headphones", currentPriceCents: 24900, currency: "EUR")
        )
        XCTAssertNil(r3.triggeredAlert)

        // Muted item suppresses notifications
        try repo.setItemMuted(id: id, isMuted: true)
        let item4 = try XCTUnwrap(repo.getItemById(id))
        let r4 = service.applyFetchedResult(
            to: item4,
            fetched: .success(title: "Headphones", currentPriceCents: 19900, currency: "EUR")
        )
        XCTAssertNil(r4.triggeredAlert)
        XCTAssertEqual(notifier.received.count, 2)
    }

    func testPriceStatsCalculatorVerdicts() {
        let history = [
            PricePoint(itemId: 1, recordedDate: "2026-12-01", priceCents: 30000),
            PricePoint(itemId: 1, recordedDate: "2026-12-02", priceCents: 28000),
            PricePoint(itemId: 1, recordedDate: "2026-12-03", priceCents: 20000)
        ]
        let bestEver = PriceStatsCalculator.calculate(history: history, currentPriceCents: 20000)
        XCTAssertEqual(bestEver.verdict, .bestPriceEver)
        XCTAssertEqual(bestEver.lowCents, 20000)
        XCTAssertEqual(bestEver.highCents, 30000)

        let great = PriceStatsCalculator.calculate(history: history, currentPriceCents: 22000)
        XCTAssertEqual(great.verdict, .greatDeal)

        let above = PriceStatsCalculator.calculate(history: history, currentPriceCents: 30000)
        XCTAssertEqual(above.verdict, .aboveAverage)

        let fair = PriceStatsCalculator.calculate(history: history, currentPriceCents: 26000)
        XCTAssertEqual(fair.verdict, .fairPrice)

        // Single data point is NOT a true historical low
        let single = PriceStatsCalculator.calculate(
            history: [PricePoint(itemId: 1, recordedDate: "2026-12-01", priceCents: 29900)],
            currentPriceCents: 29900
        )
        XCTAssertEqual(single.verdict, .insufficientData)
    }

    func testViewLayoutPreferencesBackwardCompatibilityAndGraphTheme() {
        // Legacy JSON from v0.7.3 lacks new keys; decodeIfPresent must succeed cleanly
        let legacyJSON = """
        {"ShowSidebarFilterBar":true,"ShowSidebarPriorityBars":false,"ShowBottomTotalFooter":true,"ShowPriorityPicker":false,"ShowTargetProgressBar":true,"ShowItemNotes":false,"ShowPriceStatsStrip":true,"ShowTargetAlertBar":true,"ShowGraphLegend":true,"ShowDailyHistoryLog":false}
        """
        let decoded = ViewLayoutPreferences.fromJSON(legacyJSON)
        XCTAssertTrue(decoded.showPriceGraph)
        XCTAssertEqual(decoded.graphTheme, "System")

        var custom = ViewLayoutPreferences.standard
        custom.graphTheme = "Dark"
        XCTAssertEqual(custom.activeTierName, "Standard")

        let roundTripped = ViewLayoutPreferences.fromJSON(custom.toJSON())
        XCTAssertEqual(roundTripped.graphTheme, "Dark")
        XCTAssertEqual(roundTripped.showSidebarItemQuickActions, false)
    }

    func testBackupExportImportAndCSV() throws {
        let srcRepo = try DiscountRepository(databasePath: ":memory:")
        let itemId = try srcRepo.insertItem(TrackedItem(
            shopId: "amazon.de",
            externalId: "BK1",
            url: "https://www.amazon.de/dp/BK1",
            title: "Keyboard, Wireless",
            currentPriceCents: 9900,
            lowestPriceCents: 8900,
            category: .tech,
            isFavorite: true,
            targetPriceCents: 8500,
            priority: 3,
            notes: "Great layout"
        ))
        let group = try srcRepo.createGroup(name: "Desk Setup")
        try srcRepo.setItemGroupMembership(itemId: itemId, groupId: group.id, isMember: true)
        try srcRepo.upsertDailyPrice(itemId: itemId, recordedDate: "2026-12-01", priceCents: 9900, originalPriceCents: nil, recordedUtc: Date())

        let json = try BackupService.exportJSON(repo: srcRepo)
        let dstRepo = try DiscountRepository(databasePath: ":memory:")
        let importRes = try BackupService.importJSON(json, into: dstRepo)
        XCTAssertEqual(importRes.importedItems, 1)
        XCTAssertEqual(importRes.importedGroups, 1)

        let restored = try dstRepo.getAllItems()
        XCTAssertEqual(restored.first?.title, "Keyboard, Wireless")
        XCTAssertEqual(restored.first?.priority, 3)

        let csv = try BackupService.exportWishlistCSV(repo: dstRepo)
        XCTAssertTrue(csv.contains("\"Keyboard, Wireless\""))
    }

    func testRegionalCatalogAndCurrencyConversion() {
        let siLinks = RegionalComparisonCatalog.getQuickSearchLinks(regionCode: "SI", query: "Sony XM5")
        XCTAssertTrue(siLinks.contains { $0.label == "Ceneje.si" })

        let deLinks = RegionalComparisonCatalog.getQuickSearchLinks(regionCode: "DE", query: "Sony XM5")
        XCTAssertTrue(deLinks.contains { $0.label == "Idealo.de" })

        CurrencyFormatter.updateLiveRates(eurToUsd: 1.10, eurToGbp: 0.85)
        XCTAssertEqual(CurrencyFormatter.convertCents(10000, from: "EUR", to: "USD"), 11000)
        XCTAssertEqual(CurrencyFormatter.convertCents(10000, from: "EUR", to: "EUR"), 10000)
    }

    func testGitHubUpdateParser() {
        let sample = """
        {
          "tag_name": "v0.9.0",
          "html_url": "https://github.com/Riba007Z/DiscountReminder/releases/tag/v0.9.0",
          "assets": [
            {
              "name": "WishPal-macOS.dmg",
              "browser_download_url": "https://example.com/WishPal-macOS.dmg"
            }
          ]
        }
        """.data(using: .utf8)!
        let parsed = GitHubUpdateService.parseLatestReleaseJSON(sample, currentVersion: "0.8.0")
        XCTAssertEqual(parsed?.isUpdateAvailable, true)
        XCTAssertEqual(parsed?.latestTag, "v0.9.0")
        XCTAssertEqual(parsed?.assetFileName, "WishPal-macOS.dmg")
    }

    func testGitHubRollingReleaseUsesAssetUpdatedAtAndBuildNumber() {
        let sample = """
        {
          "tag_name": "macos-latest",
          "name": "WishPal for macOS v0.7.6.1 (build 12)",
          "body": "WishPal v0.7.6.1 build:12 (commit abc1234)",
          "published_at": "2026-12-19T00:09:50Z",
          "html_url": "https://github.com/po6431/DiscountReminder/releases/tag/macos-latest",
          "assets": [
            {
              "name": "WishPal-macOS.zip",
              "updated_at": "2026-12-20T21:57:26Z",
              "browser_download_url": "https://example.com/WishPal-macOS.zip"
            }
          ]
        }
        """.data(using: .utf8)!
        let parsed = GitHubUpdateService.parseLatestReleaseJSON(sample, currentVersion: "0.7.6")
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.isUpdateAvailable, true)
        XCTAssertEqual(parsed?.buildNumber, 12)
        XCTAssertEqual(parsed?.releaseVersion, "0.7.6.1")
        XCTAssertEqual(parsed?.assetFileName, "WishPal-macOS.zip")
        XCTAssertEqual(parsed?.displayLabel, "v0.7.6.1 (build 12)")
        let expectedAssetDate = DateFormatting.date(fromISO8601: "2026-12-20T21:57:26Z")
        XCTAssertEqual(parsed?.publishedAt, expectedAssetDate)
    }

    func testRefreshItemUsesBrowserFallbackWhenRateLimited() async throws {
        let repo = try DiscountRepository(databasePath: ":memory:")
        let notifier = SpyNotifier()
        let shop = StubShopProvider { _ in
            .failure(.rateLimitedOrBlocked, "HTTP 403 blocked")
        }
        let fallback = StubBrowserFallback { _ in
            .success(title: "Sony WH-1000XM5", currentPriceCents: 27900, currency: "EUR")
        }
        let shops = ShopRegistry(providers: [shop], fallback: shop)
        let service = PriceCheckService(
            repo: repo,
            shops: shops,
            notifier: notifier,
            browserFallback: fallback
        )

        let id = try repo.insertItem(TrackedItem(
            shopId: "amazon.de",
            externalId: "FB1",
            url: "https://www.amazon.de/dp/FB1",
            title: "Sony WH-1000XM5",
            currentPriceCents: 30000,
            lowestPriceCents: 29000
        ))
        let item = try XCTUnwrap(repo.getItemById(id))

        let result = await service.refreshItem(item)
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(result.item?.currentPriceCents, 27900)
        XCTAssertEqual(result.item?.lowestPriceCents, 27900)
        XCTAssertEqual(result.triggeredAlert, .historicalLow)
        XCTAssertEqual(shop.requestedURLs.count, 1)
        XCTAssertEqual(fallback.requestedURLs.count, 1)
        XCTAssertEqual(notifier.received.count, 1)

        // When fallback detects a CAPTCHA and returns nil, preserve original error handling.
        let captchaFallback = StubBrowserFallback { _ in nil }
        let blockedService = PriceCheckService(
            repo: repo,
            shops: shops,
            notifier: notifier,
            browserFallback: captchaFallback
        )
        let currentItem = try XCTUnwrap(repo.getItemById(id))
        let blockedResult = await blockedService.refreshItem(currentItem)
        XCTAssertFalse(blockedResult.isSuccess)
        XCTAssertEqual(blockedResult.errorMessage, "HTTP 403 blocked")
        XCTAssertEqual(blockedResult.item?.currentPriceCents, 27900)
        XCTAssertEqual(captchaFallback.requestedURLs.count, 1)
    }

    func testRefreshDueItemsRespectsIntervalHours() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_766_000_000)
        let repo = try DiscountRepository(databasePath: ":memory:")
        let shop = StubShopProvider { url in
            .success(title: "Product \(url.lastPathComponent)", currentPriceCents: 19900, currency: "EUR")
        }
        let shops = ShopRegistry(providers: [shop], fallback: shop)
        let service = PriceCheckService(
            repo: repo,
            shops: shops,
            nowProvider: { fixedNow }
        )

        let neverId = try repo.insertItem(TrackedItem(
            shopId: "example.com",
            externalId: "NEVER",
            url: "https://example.com/item/never",
            title: "Never Checked",
            currentPriceCents: 25000,
            lowestPriceCents: 25000,
            lastCheckedUtc: nil
        ))
        let staleId = try repo.insertItem(TrackedItem(
            shopId: "example.com",
            externalId: "STALE",
            url: "https://example.com/item/stale",
            title: "Stale Item",
            currentPriceCents: 25000,
            lowestPriceCents: 25000,
            lastCheckedUtc: fixedNow.addingTimeInterval(-7 * 3600)
        ))
        let freshId = try repo.insertItem(TrackedItem(
            shopId: "example.com",
            externalId: "FRESH",
            url: "https://example.com/item/fresh",
            title: "Fresh Item",
            currentPriceCents: 25000,
            lowestPriceCents: 25000,
            lastCheckedUtc: fixedNow.addingTimeInterval(-2 * 3600)
        ))

        let counts = await service.refreshDueItems(intervalHours: 6)
        XCTAssertEqual(counts.succeeded, 2)
        XCTAssertEqual(counts.failed, 0)

        let requested = Set(shop.requestedURLs.map { $0.absoluteString })
        XCTAssertTrue(requested.contains("https://example.com/item/never"))
        XCTAssertTrue(requested.contains("https://example.com/item/stale"))
        XCTAssertFalse(requested.contains("https://example.com/item/fresh"))

        XCTAssertEqual(try repo.getItemById(neverId)?.currentPriceCents, 19900)
        XCTAssertEqual(try repo.getItemById(staleId)?.currentPriceCents, 19900)
        XCTAssertEqual(try repo.getItemById(freshId)?.currentPriceCents, 25000)
    }

    func testBackupServiceRoundTripsGroupDetailsAndCustomSortOrder() throws {
        let srcRepo = try DiscountRepository(databasePath: ":memory:")
        let id1 = try srcRepo.insertItem(TrackedItem(
            shopId: "amazon.de",
            externalId: "ORD_A",
            url: "https://www.amazon.de/dp/ORD_A",
            title: "First Item",
            currentPriceCents: 15000
        ))
        let id2 = try srcRepo.insertItem(TrackedItem(
            shopId: "amazon.de",
            externalId: "ORD_B",
            url: "https://www.amazon.de/dp/ORD_B",
            title: "Second Item",
            currentPriceCents: 25000
        ))
        try srcRepo.saveItemsOrder([id2, id1])

        let g1 = try srcRepo.createGroup(name: "Gifts", colorHex: "#FF9F0A", excludeFromTotal: true)
        let g2 = try srcRepo.createGroup(name: "Audio", colorHex: "#BF5AF2", excludeFromTotal: false)
        try srcRepo.saveGroupsOrder([g2.id, g1.id])
        try srcRepo.setItemGroupMembership(itemId: id1, groupId: g1.id, isMember: true)
        try srcRepo.setItemGroupMembership(itemId: id2, groupId: g2.id, isMember: true)

        let json = try BackupService.exportJSON(repo: srcRepo)
        let dstRepo = try DiscountRepository(databasePath: ":memory:")
        let res = try BackupService.importJSON(json, into: dstRepo)
        XCTAssertEqual(res.importedItems, 2)
        XCTAssertEqual(res.importedGroups, 2)

        let restoredGroups = try dstRepo.getAllGroups()
        XCTAssertEqual(restoredGroups.map(\.name), ["Audio", "Gifts"])
        XCTAssertEqual(restoredGroups[0].colorHex, "#BF5AF2")
        XCTAssertEqual(restoredGroups[0].excludeFromTotal, false)
        XCTAssertEqual(restoredGroups[1].colorHex, "#FF9F0A")
        XCTAssertEqual(restoredGroups[1].excludeFromTotal, true)

        let restoredItems = Dictionary(uniqueKeysWithValues: try dstRepo.getAllItems().map { ($0.externalId, $0) })
        XCTAssertEqual(restoredItems["ORD_B"]?.sortOrder, 0)
        XCTAssertEqual(restoredItems["ORD_A"]?.sortOrder, 1)
    }

    func testSemVerPrereleaseComparisonAndParsing() throws {
        let p1 = try XCTUnwrap(GitHubUpdateService.tryParseSemVer("v0.8.0-preview-1"))
        let p2 = try XCTUnwrap(GitHubUpdateService.tryParseSemVer("0.8.0-preview-2"))
        let p10 = try XCTUnwrap(GitHubUpdateService.tryParseSemVer("0.8.0-preview-10"))
        let stable = try XCTUnwrap(GitHubUpdateService.tryParseSemVer("0.8.0"))
        let rev = try XCTUnwrap(GitHubUpdateService.tryParseSemVer("0.7.6.1"))
        let base = try XCTUnwrap(GitHubUpdateService.tryParseSemVer("0.7.6"))

        XCTAssertTrue(p1 < p2)
        XCTAssertTrue(p2 < p10)
        XCTAssertTrue(p10 < stable)
        XCTAssertTrue(base < rev)
        XCTAssertTrue(rev < p1)
        XCTAssertTrue(GitHubUpdateService.isReleaseNewerThanCurrent(releaseTag: "0.8.0-preview-5", currentVersion: "0.8.0-preview-1"))
        XCTAssertTrue(GitHubUpdateService.isReleaseNewerThanCurrent(releaseTag: "0.8.0", currentVersion: "0.8.0-preview-5"))
        XCTAssertFalse(GitHubUpdateService.isReleaseNewerThanCurrent(releaseTag: "0.8.0-preview-5", currentVersion: "0.8.0"))
    }

    func testParseRepoMaintainerPermissionJSON() {
        let admin = #"{"permissions":{"admin":true,"maintain":false,"push":false,"pull":true}}"#.data(using: .utf8)!
        let maintain = #"{"permissions":{"admin":false,"maintain":true,"push":false,"pull":true}}"#.data(using: .utf8)!
        let push = #"{"permissions":{"admin":false,"maintain":false,"push":true,"pull":true}}"#.data(using: .utf8)!
        let pullOnly = #"{"permissions":{"admin":false,"maintain":false,"push":false,"pull":true}}"#.data(using: .utf8)!
        let missing = #"{"full_name":"Riba007Z/WishPal"}"#.data(using: .utf8)!

        XCTAssertTrue(GitHubUpdateService.parseRepoMaintainerPermissionJSON(admin))
        XCTAssertTrue(GitHubUpdateService.parseRepoMaintainerPermissionJSON(maintain))
        XCTAssertTrue(GitHubUpdateService.parseRepoMaintainerPermissionJSON(push))
        XCTAssertFalse(GitHubUpdateService.parseRepoMaintainerPermissionJSON(pullOnly))
        XCTAssertFalse(GitHubUpdateService.parseRepoMaintainerPermissionJSON(missing))
    }

    func testParseReleasesListJSONSelectsDraftAndPrereleaseForOwnerChannel() {
        let listJSON = """
        [
          {
            "tag_name": "v0.9.1",
            "name": "WishPal v0.9.1",
            "draft": false,
            "prerelease": false,
            "html_url": "https://github.com/po6431/DiscountReminder/releases/tag/v0.9.1",
            "assets": [
              {
                "name": "WishPal-macOS.zip",
                "url": "https://api.github.com/repos/po6431/DiscountReminder/releases/assets/101",
                "browser_download_url": "https://github.com/po6431/DiscountReminder/releases/download/v0.9.1/WishPal-macOS.zip"
              }
            ]
          },
          {
            "tag_name": "v0.9.2-preview-3",
            "name": "WishPal v0.9.2-preview-3",
            "draft": true,
            "prerelease": true,
            "html_url": "https://github.com/po6431/DiscountReminder/releases/tag/v0.9.2-preview-3",
            "assets": [
              {
                "name": "WishPal-macOS.zip",
                "url": "https://api.github.com/repos/po6431/DiscountReminder/releases/assets/202",
                "browser_download_url": "https://github.com/po6431/DiscountReminder/releases/download/v0.9.2-preview-3/WishPal-macOS.zip"
              }
            ]
          }
        ]
        """.data(using: .utf8)!

        let parsed = GitHubUpdateService.parseReleasesListJSON(
            listJSON,
            currentVersion: "0.9.1",
            currentVersionTag: "0.9.1"
        )
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.isUpdateAvailable, true)
        XCTAssertEqual(parsed?.latestTag, "v0.9.2-preview-3")
        XCTAssertEqual(parsed?.isPrereleaseOrDraft, true)
        XCTAssertEqual(parsed?.apiAssetURL, "https://api.github.com/repos/po6431/DiscountReminder/releases/assets/202")
    }

    func testOwnerPreviewCredentialStoreRoundTripAndEnvOverride() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("WishPalCredTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let fileURL = tmpDir.appendingPathComponent("owner-preview.dat")

        let store = OwnerPreviewCredentialStore(fileURL: fileURL, environmentProvider: { [:] })
        XCTAssertFalse(store.hasSavedToken())
        XCTAssertNil(store.loadToken())

        try store.saveToken("ghp_testToken1234567890")
        XCTAssertTrue(store.hasSavedToken())
        XCTAssertEqual(store.loadToken(), "ghp_testToken1234567890")

        // Stored bytes must be encrypted, not plaintext
        let rawBytes = try Data(contentsOf: fileURL)
        XCTAssertFalse(String(decoding: rawBytes, as: UTF8.self).contains("ghp_testToken1234567890"))

        // Environment variable takes precedence over file
        let envStore = OwnerPreviewCredentialStore(
            fileURL: fileURL,
            environmentProvider: { [OwnerPreviewCredentialStore.envVarName: "ghp_envOverride999"] }
        )
        XCTAssertTrue(envStore.hasSavedToken())
        XCTAssertEqual(envStore.loadToken(), "ghp_envOverride999")

        store.clearToken()
        XCTAssertFalse(store.hasSavedToken())
        XCTAssertNil(store.loadToken())
    }
}
