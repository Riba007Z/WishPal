@testable import DiscountReminderCore
import XCTest

final class ViewLayoutPreferencesTests: XCTestCase {
    func testLayoutPresetsStorePagePreviewDefaults() throws {
        XCTAssertFalse(ViewLayoutPreferences.minimal.showStorePagePreview)
        XCTAssertTrue(ViewLayoutPreferences.standard.showStorePagePreview)
        XCTAssertTrue(ViewLayoutPreferences.advanced.showStorePagePreview)

        XCTAssertEqual(AppSettings.default.viewLayout, .standard)
        XCTAssertEqual(AppSettings.default.storePagePreviewExpanded, false)
        XCTAssertEqual(AppSettings.default.storePagePreviewHeight, 420)
        XCTAssertEqual(AppSettings.default.storePagePreviewAspectRatio, "16:10")
        XCTAssertEqual(AppSettings.default.storePagePreviewZoomPercent, 100)
        XCTAssertEqual(AppSettings.default.storePagePreviewIdleMinutes, 2)
        XCTAssertEqual(AppSettings.default.storePagePreviewMuted, true)

        let repo = try DiscountRepository(databasePath: ":memory:")
        let fresh = try repo.getSettings()
        XCTAssertEqual(fresh.viewLayout, .standard)
        XCTAssertTrue(fresh.viewLayout.showStorePagePreview)
    }

    func testLegacyJsonWithoutStorePagePreviewDefaultsToTrueAndStandardTier() {
        let legacyStandardJSON = """
        {"ShowSidebarFilterBar":true,"ShowSidebarPriorityBars":false,"ShowBottomTotalFooter":true,"ShowPriorityPicker":false,"ShowTargetProgressBar":true,"ShowItemNotes":false,"ShowPriceStatsStrip":true,"ShowTargetAlertBar":true,"ShowGraphLegend":true,"ShowDailyHistoryLog":false,"ShowSidebarItemQuickActions":false,"ShowPriceGraph":true,"GraphTheme":"System"}
        """
        let decoded = ViewLayoutPreferences.fromJSON(legacyStandardJSON)
        XCTAssertTrue(decoded.showStorePagePreview)
        XCTAssertEqual(decoded.activeTierName, "Standard")

        var hiddenPreview = ViewLayoutPreferences.standard
        hiddenPreview.showStorePagePreview = false
        let roundTripped = ViewLayoutPreferences.fromJSON(hiddenPreview.toJSON())
        XCTAssertFalse(roundTripped.showStorePagePreview)
        XCTAssertEqual(roundTripped.activeTierName, "Custom")
    }

    func testSaveStorePagePreviewStateClampsHeight() throws {
        let repo = try DiscountRepository(databasePath: ":memory:")

        try repo.saveStorePagePreviewState(expanded: true, height: 100)
        var settings = try repo.getSettings()
        XCTAssertTrue(settings.storePagePreviewExpanded)
        XCTAssertEqual(settings.storePagePreviewHeight, 220)

        try repo.saveStorePagePreviewState(expanded: false, height: 5000)
        settings = try repo.getSettings()
        XCTAssertFalse(settings.storePagePreviewExpanded)
        XCTAssertEqual(settings.storePagePreviewHeight, 1100)

        try repo.saveStorePagePreviewState(expanded: true, height: 640)
        settings = try repo.getSettings()
        XCTAssertTrue(settings.storePagePreviewExpanded)
        XCTAssertEqual(settings.storePagePreviewHeight, 640)
    }

    func testSaveStorePagePreviewOptionsClampsAndNormalizesDefaults() throws {
        let repo = try DiscountRepository(databasePath: ":memory:")

        // Defaults on fresh DB
        let initial = try repo.getSettings()
        XCTAssertEqual(initial.storePagePreviewAspectRatio, "16:10")
        XCTAssertEqual(initial.storePagePreviewZoomPercent, 100)
        XCTAssertEqual(initial.storePagePreviewIdleMinutes, 2)
        XCTAssertTrue(initial.storePagePreviewMuted)

        // Invalid aspect ratio normalizes to 16:10; out-of-range zoom & idle clamp cleanly
        try repo.saveStorePagePreviewOptions(
            aspectRatio: "21:9",
            zoomPercent: 20,
            idleMinutes: -5,
            muted: false
        )
        var settings = try repo.getSettings()
        XCTAssertEqual(settings.storePagePreviewAspectRatio, "16:10")
        XCTAssertEqual(settings.storePagePreviewZoomPercent, 50)
        XCTAssertEqual(settings.storePagePreviewIdleMinutes, 0)
        XCTAssertFalse(settings.storePagePreviewMuted)

        // Valid upper-bound and allowed aspect ratio
        try repo.saveStorePagePreviewOptions(
            aspectRatio: "Full",
            zoomPercent: 250,
            idleMinutes: 999,
            muted: true
        )
        settings = try repo.getSettings()
        XCTAssertEqual(settings.storePagePreviewAspectRatio, "Full")
        XCTAssertEqual(settings.storePagePreviewZoomPercent, 150)
        XCTAssertEqual(settings.storePagePreviewIdleMinutes, 60)
        XCTAssertTrue(settings.storePagePreviewMuted)
    }
}
