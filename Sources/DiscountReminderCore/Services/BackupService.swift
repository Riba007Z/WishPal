import Foundation

public struct BackupImportResult: Sendable {
    public let importedItems: Int
    public let updatedExisting: Int
    public let importedGroups: Int

    public init(importedItems: Int, updatedExisting: Int, importedGroups: Int) {
        self.importedItems = importedItems
        self.updatedExisting = updatedExisting
        self.importedGroups = importedGroups
    }
}

public enum BackupService {
    private struct BackupGroupDetail: Codable {
        var name: String
        var colorHex: String?
        var excludeFromTotal: Bool?
        var sortOrder: Int?
    }

    private struct BackupDocument: Codable {
        var formatVersion: Int = 1
        var exportedUtc: String
        var groups: [String]
        var groupDetails: [BackupGroupDetail]?
        var items: [BackupItem]
    }

    private struct BackupItem: Codable {
        var shopId: String
        var externalId: String
        var url: String
        var title: String
        var imageUrl: String?
        var currency: String
        var currentPriceCents: Int?
        var originalPriceCents: Int?
        var discountPercent: Int?
        var lowestPriceCents: Int?
        var targetPriceCents: Int?
        var priority: Int?
        var notes: String?
        var category: String
        var isFavorite: Bool
        var sortOrder: Int?
        var groups: [String]
        var history: [BackupPricePoint]
        var extraSources: [BackupSource]
    }

    private struct BackupPricePoint: Codable {
        var date: String
        var priceCents: Int
        var originalPriceCents: Int?
    }

    private struct BackupSource: Codable {
        var sourceName: String
        var url: String
        var colorHex: String
        var currency: String
        var currentPriceCents: Int?
        var history: [BackupPricePoint]
    }

    public static func exportJSON(repo: DiscountRepository, onlyGroupId: Int64? = nil) throws -> String {
        let allItems = try repo.getAllItems()
        let allGroups = try repo.getAllGroups()
        let memberships = try repo.getAllGroupMemberships()
        let groupNameById = Dictionary(uniqueKeysWithValues: allGroups.map { ($0.id, $0.name) })

        let itemsToExport: [TrackedItem]
        if let onlyGroupId {
            itemsToExport = allItems.filter { memberships[$0.id]?.contains(onlyGroupId) == true }
        } else {
            itemsToExport = allItems
        }

        let groupsToExport: [ItemGroup]
        if let onlyGroupId {
            groupsToExport = allGroups.filter { $0.id == onlyGroupId }
        } else {
            groupsToExport = allGroups
        }
        let groupNames = groupsToExport.map(\.name)
        let groupDetails = groupsToExport.map {
            BackupGroupDetail(
                name: $0.name,
                colorHex: $0.colorHex,
                excludeFromTotal: $0.excludeFromTotal,
                sortOrder: $0.sortOrder
            )
        }

        var backupItems: [BackupItem] = []
        for item in itemsToExport {
            let history = try repo.getPriceHistory(itemId: item.id).map {
                BackupPricePoint(date: $0.recordedDate, priceCents: $0.priceCents, originalPriceCents: $0.originalPriceCents)
            }
            let sources = try repo.getItemSources(itemId: item.id)
            var backupSources: [BackupSource] = []
            for src in sources {
                let sh = try repo.getSourcePriceHistory(sourceId: src.id).map {
                    BackupPricePoint(date: $0.recordedDate, priceCents: $0.priceCents, originalPriceCents: nil)
                }
                backupSources.append(BackupSource(
                    sourceName: src.sourceName,
                    url: src.url,
                    colorHex: src.colorHex,
                    currency: src.currency,
                    currentPriceCents: src.currentPriceCents,
                    history: sh
                ))
            }
            let assignedGroups = (memberships[item.id] ?? []).compactMap { groupNameById[$0] }.sorted()
            backupItems.append(BackupItem(
                shopId: item.shopId,
                externalId: item.externalId,
                url: item.url,
                title: item.title,
                imageUrl: item.imageUrl,
                currency: item.currency,
                currentPriceCents: item.currentPriceCents,
                originalPriceCents: item.originalPriceCents,
                discountPercent: item.discountPercent,
                lowestPriceCents: item.lowestPriceCents,
                targetPriceCents: item.targetPriceCents,
                priority: item.priority,
                notes: item.notes,
                category: item.category.rawValue,
                isFavorite: item.isFavorite,
                sortOrder: item.sortOrder,
                groups: assignedGroups,
                history: history,
                extraSources: backupSources
            ))
        }

        let doc = BackupDocument(
            exportedUtc: DateFormatting.iso8601String(from: Date()),
            groups: groupNames,
            groupDetails: groupDetails,
            items: backupItems
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(doc)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    public static func importJSON(_ json: String, into repo: DiscountRepository) throws -> BackupImportResult {
        guard let data = json.data(using: .utf8) else {
            return BackupImportResult(importedItems: 0, updatedExisting: 0, importedGroups: 0)
        }
        let doc = try JSONDecoder().decode(BackupDocument.self, from: data)
        let now = Date()

        var existingGroups: [String: Int64] = [:]
        for g in try repo.getAllGroups() {
            existingGroups[g.name.lowercased()] = g.id
        }

        var importedItems = 0
        var updatedExisting = 0
        var importedGroups = 0

        try repo.performTransaction {
            if let groupDetails = doc.groupDetails, !groupDetails.isEmpty {
                let sortedDetails = groupDetails.sorted { ($0.sortOrder ?? 0) < ($1.sortOrder ?? 0) }
                var orderedGroupIds: [Int64] = []
                for gd in sortedDetails {
                    let trimmed = gd.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { continue }
                    let gid: Int64
                    if let existingId = existingGroups[trimmed.lowercased()] {
                        gid = existingId
                    } else {
                        let created = try repo.createGroup(name: trimmed)
                        gid = created.id
                        existingGroups[created.name.lowercased()] = gid
                        importedGroups += 1
                    }
                    if let hex = gd.colorHex?.trimmingCharacters(in: .whitespacesAndNewlines), !hex.isEmpty {
                        try repo.setGroupColor(id: gid, colorHex: hex)
                    }
                    try repo.setGroupExcludeFromTotal(id: gid, excludeFromTotal: gd.excludeFromTotal ?? false)
                    orderedGroupIds.append(gid)
                }
                if !orderedGroupIds.isEmpty {
                    try repo.saveGroupsOrder(orderedGroupIds)
                }
            }

            for name in doc.groups {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, existingGroups[trimmed.lowercased()] == nil else { continue }
                let created = try repo.createGroup(name: trimmed)
                existingGroups[created.name.lowercased()] = created.id
                importedGroups += 1
            }

            var importedItemOrder: [(itemId: Int64, sortOrder: Int, index: Int)] = []
            var itemIndex = 0

            for bi in doc.items {
                guard !bi.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !bi.shopId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !bi.externalId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    continue
                }

                let existing = try repo.getItemByExternalId(shopId: bi.shopId, externalId: bi.externalId)
                let itemId: Int64
                if let existing {
                    itemId = existing.id
                    if let target = bi.targetPriceCents, target > 0, existing.targetPriceCents == nil {
                        try repo.setItemTargetPrice(id: itemId, targetPriceCents: target)
                    }
                    updatedExisting += 1
                } else {
                    let item = TrackedItem(
                        shopId: bi.shopId,
                        externalId: bi.externalId,
                        url: bi.url,
                        title: bi.title.isEmpty ? bi.url : bi.title,
                        imageUrl: bi.imageUrl,
                        currency: bi.currency.isEmpty ? "EUR" : bi.currency,
                        currentPriceCents: bi.currentPriceCents,
                        originalPriceCents: bi.originalPriceCents,
                        discountPercent: bi.discountPercent,
                        lowestPriceCents: bi.lowestPriceCents ?? bi.currentPriceCents,
                        lastCheckedUtc: now,
                        createdUtc: now,
                        category: ProductCategory.parse(bi.category),
                        isFavorite: bi.isFavorite,
                        targetPriceCents: bi.targetPriceCents,
                        priority: bi.priority ?? 0,
                        notes: bi.notes,
                        sortOrder: bi.sortOrder ?? 0
                    )
                    itemId = try repo.insertItem(item)
                    importedItems += 1
                }

                importedItemOrder.append((itemId: itemId, sortOrder: bi.sortOrder ?? 0, index: itemIndex))
                itemIndex += 1

                for gName in bi.groups {
                    let trimmed = gName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { continue }
                    let gid: Int64
                    if let existingId = existingGroups[trimmed.lowercased()] {
                        gid = existingId
                    } else {
                        let created = try repo.createGroup(name: trimmed)
                        gid = created.id
                        existingGroups[created.name.lowercased()] = gid
                        importedGroups += 1
                    }
                    try repo.setItemGroupMembership(itemId: itemId, groupId: gid, isMember: true)
                }

                for h in bi.history where h.priceCents > 0 {
                    try repo.upsertDailyPrice(
                        itemId: itemId,
                        recordedDate: h.date,
                        priceCents: h.priceCents,
                        originalPriceCents: h.originalPriceCents,
                        recordedUtc: now
                    )
                }

                for src in bi.extraSources where !src.url.isEmpty {
                    let savedSrc = try repo.addOrUpdateItemSource(
                        itemId: itemId,
                        sourceName: src.sourceName.isEmpty ? src.url : src.sourceName,
                        url: src.url,
                        colorHex: src.colorHex.isEmpty ? "#0A84FF" : src.colorHex,
                        currency: src.currency.isEmpty ? "EUR" : src.currency,
                        currentPriceCents: src.currentPriceCents,
                        checkedUtc: now
                    )
                    for sh in src.history where sh.priceCents > 0 {
                        try repo.upsertSourceDailyPrice(
                            sourceId: savedSrc.id,
                            recordedDate: sh.date,
                            priceCents: sh.priceCents,
                            recordedUtc: now
                        )
                    }
                }
            }

            if importedItemOrder.contains(where: { $0.sortOrder != 0 }) {
                let orderedIds = importedItemOrder
                    .sorted { $0.sortOrder != $1.sortOrder ? $0.sortOrder < $1.sortOrder : $0.index < $1.index }
                    .map(\.itemId)
                try repo.saveItemsOrder(orderedIds)
            }
        }

        return BackupImportResult(importedItems: importedItems, updatedExisting: updatedExisting, importedGroups: importedGroups)
    }

    public static func exportWishlistCSV(repo: DiscountRepository) throws -> String {
        let items = try repo.getAllItems()
        var lines: [String] = [
            "Title,Store,Category,Currency,CurrentPrice,OriginalPrice,DiscountPercent,LowestPrice,TargetPrice,Priority,Favorite,InStock,URL,Notes"
        ]
        for item in items {
            let row = [
                csvEscape(item.title),
                csvEscape(item.shopId),
                csvEscape(item.category.rawValue),
                csvEscape(item.currency),
                formatDecimal(item.currentPriceCents),
                formatDecimal(item.originalPriceCents),
                item.discountPercent.map(String.init) ?? "",
                formatDecimal(item.lowestPriceCents),
                formatDecimal(item.targetPriceCents),
                "\(item.priority)",
                item.isFavorite ? "true" : "false",
                item.isInStock ? "true" : "false",
                csvEscape(item.url),
                csvEscape(item.notes ?? "")
            ].joined(separator: ",")
            lines.append(row)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func exportItemHistoryCSV(item: TrackedItem, history: [PricePoint]) -> String {
        var lines: [String] = ["Date,Currency,Price,OriginalPrice,Title"]
        for pt in history {
            let row = [
                csvEscape(pt.recordedDate),
                csvEscape(item.currency),
                formatDecimal(pt.priceCents),
                formatDecimal(pt.originalPriceCents),
                csvEscape(item.title)
            ].joined(separator: ",")
            lines.append(row)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func formatDecimal(_ cents: Int?) -> String {
        guard let cents else { return "" }
        return String(format: "%.2f", Double(cents) / 100.0)
    }

    private static func csvEscape(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }
}
