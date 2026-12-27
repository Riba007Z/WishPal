import AppKit
import DiscountReminderCore
import SwiftUI

private final class ItemDetailDraftState: ObservableObject {
    @Published var isEditingTitle = false
    @Published var titleDraft = ""
    @Published var targetDraft = ""
    @Published var notesDraft = ""
}

public struct ItemDetailView: View {
    @ObservedObject var viewModel: DashboardViewModel
    let isMenuBarPopover: Bool
    @Environment(\.accentPalette) private var accent

    @StateObject private var drafts = ItemDetailDraftState()

    public init(viewModel: DashboardViewModel, isMenuBarPopover: Bool = false) {
        self.viewModel = viewModel
        self.isMenuBarPopover = isMenuBarPopover
    }

    public var body: some View {
        Group {
            if let item = viewModel.selectedItem {
                let stats = viewModel.selectedItemStats
                ScrollView {
                    VStack(spacing: 14) {
                        headerCard(item, stats: stats)

                        if viewModel.viewLayout.showPriceStatsStrip {
                            priceStatsStrip(stats: stats)
                        }

                        if viewModel.viewLayout.showTargetAlertBar {
                            targetAlertBar(item)
                        }

                        if viewModel.viewLayout.showPriceGraph {
                            PriceHistoryChartView(viewModel: viewModel, item: item)
                        }

                        if viewModel.viewLayout.showDailyHistoryLog {
                            historyLogSection(item)
                        }

                        comparisonSourcesCard(item)

                        if viewModel.viewLayout.showItemNotes {
                            notesCard(item)
                        }

                        if viewModel.viewLayout.showStorePagePreview {
                            StorePagePreviewSectionView(
                                viewModel: viewModel,
                                item: item,
                                controller: viewModel.storePreviewController,
                                isMenuBarPopover: isMenuBarPopover
                            )
                        }
                    }
                    .padding(16)
                }
                .onAppear { syncDrafts(for: item) }
                .onChange(of: item.id) { _, _ in syncDrafts(for: item) }
                .onChange(of: item.targetPriceCents) { _, newValue in
                    let formatted = newValue.map { String(format: "%.2f", Double($0) / 100.0) } ?? ""
                    if drafts.targetDraft != formatted {
                        drafts.targetDraft = formatted
                    }
                }
                .onChange(of: item.title) { _, newTitle in
                    if !drafts.isEditingTitle && drafts.titleDraft != newTitle {
                        drafts.titleDraft = newTitle
                    }
                }
                .onChange(of: item.notes) { _, newNotes in
                    let next = newNotes ?? ""
                    if drafts.notesDraft != next {
                        drafts.notesDraft = next
                    }
                }
            } else {
                emptyState
            }
        }
    }

    private func syncDrafts(for item: TrackedItem) {
        if drafts.isEditingTitle { drafts.isEditingTitle = false }
        if drafts.titleDraft != item.title { drafts.titleDraft = item.title }
        let formattedTarget = item.targetPriceCents.map { String(format: "%.2f", Double($0) / 100.0) } ?? ""
        if drafts.targetDraft != formattedTarget { drafts.targetDraft = formattedTarget }
        let nextNotes = item.notes ?? ""
        if drafts.notesDraft != nextNotes { drafts.notesDraft = nextNotes }
    }

    /// Static relative time label so SwiftUI doesn't register a 1Hz live countdown timer per visible item.
    private static func relativeCheckedLabel(for date: Date) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        if seconds < 60 { return "Checked just now" }
        let minutes = seconds / 60
        if minutes < 60 { return "Checked \(minutes)m ago" }
        let hours = minutes / 60
        if hours < 24 { return "Checked \(hours)h ago" }
        let days = hours / 24
        if days < 30 { return "Checked \(days)d ago" }
        let months = days / 30
        return "Checked \(months)mo ago"
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 14) {
            WishPalLogoView(palette: viewModel.settings.accentPalette, size: 54)
                .shadow(color: accent.primary.opacity(0.28), radius: 14, x: 0, y: 6)

            VStack(spacing: 4) {
                Text("Welcome to WishPal")
                    .scaledFont(size: 19, weight: .bold)
                Text("Track prices across stores locally on your Mac — no account needed.")
                    .scaledFont(size: 12.5)
                    .foregroundStyle(Color.secondary)
                    .multilineTextAlignment(.center)
            }

            VStack(alignment: .leading, spacing: 11) {
                welcomeStep(
                    number: "1",
                    title: "Search or paste any product URL",
                    detail: "Add items from Amazon or any other webshop using the bar above."
                )
                welcomeStep(
                    number: "2",
                    title: "Click the graph to set a target price",
                    detail: "Compare other stores on the same chart and organize items into groups."
                )
                welcomeStep(
                    number: "3",
                    title: "Get notified on drops",
                    detail: "WishPal checks prices in the background and alerts you on sales, target hits, and historical lows."
                )
            }
            .frame(maxWidth: 410, alignment: .leading)
            .padding(.top, 4)

            HStack(spacing: 10) {
                Button {
                    viewModel.isAddBarVisible = true
                } label: {
                    Label("Search or Add Product", systemImage: "magnifyingglass")
                }
                .buttonStyle(ApplePrimaryPillButtonStyle())

                Button {
                    viewModel.openBrowserCapture()
                } label: {
                    Label("Open Browser Capture", systemImage: "safari")
                }
                .buttonStyle(AppleGlassButtonStyle())
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: 480)
        .glassCard(cornerRadius: 14, padding: 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private func welcomeStep(number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Text(number)
                .scaledFont(size: 11.5, weight: .semibold)
                .foregroundStyle(accent.primary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(accent.soft).allowsHitTesting(false))
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .scaledFont(size: 12.5, weight: .semibold)
                    .foregroundStyle(Color.primary)
                Text(detail)
                    .scaledFont(size: 11.5)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Product Header Card

    private func headerCard(_ item: TrackedItem, stats: PriceStatsSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                CachedProductImage(
                    urlString: item.imageUrl,
                    maxPixelSize: 192,
                    contentMode: .fit
                ) {
                    Image(systemName: item.category.sfSymbol)
                        .scaledFont(size: 30)
                        .foregroundStyle(Color.secondary)
                }
                .frame(width: 96, height: 96)
                .background(Color.primary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                        .allowsHitTesting(false)
                )

                VStack(alignment: .leading, spacing: 6) {
                    if drafts.isEditingTitle {
                        HStack(spacing: 6) {
                            TextField("Product title", text: $drafts.titleDraft)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit {
                                    if viewModel.updateTitle(item, newTitle: drafts.titleDraft) {
                                        drafts.isEditingTitle = false
                                    }
                                }
                            Button("Save") {
                                if viewModel.updateTitle(item, newTitle: drafts.titleDraft) {
                                    drafts.isEditingTitle = false
                                }
                            }
                            .buttonStyle(ApplePrimaryPillButtonStyle())
                            Button("Cancel") {
                                drafts.titleDraft = item.title
                                drafts.isEditingTitle = false
                            }
                            .buttonStyle(AppleGlassButtonStyle())
                        }
                    } else {
                        Text(item.title)
                            .scaledFont(size: 17, weight: .bold)
                            .lineLimit(2)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                drafts.titleDraft = item.title
                                drafts.isEditingTitle = true
                            }
                            .help("Click to rename")
                    }

                    HStack(spacing: 8) {
                        Label(item.shopId, systemImage: "storefront")
                        if let checked = item.lastCheckedUtc {
                            Text("·")
                            Text(Self.relativeCheckedLabel(for: checked))
                        }
                        if let ean = item.ean, !ean.isEmpty {
                            Text("·")
                            Button {
                                viewModel.copyToClipboard(ean, label: "EAN copied")
                            } label: {
                                HStack(spacing: 3) {
                                    Text("EAN \(ean)")
                                        .fontDesign(.monospaced)
                                    Image(systemName: "doc.on.doc")
                                        .scaledFont(size: 8.5)
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                                .overlay(
                                    Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                                        .allowsHitTesting(false)
                                )
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .help("Click to copy EAN")
                        }

                        Menu {
                            ForEach(ProductCategory.allCases) { cat in
                                Button {
                                    viewModel.updateCategory(item, category: cat)
                                } label: {
                                    if item.category == cat {
                                        Label(cat.displayName, systemImage: "checkmark")
                                    } else {
                                        Label(cat.displayName, systemImage: cat.sfSymbol)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: item.category.sfSymbol)
                                    .scaledFont(size: 9.5)
                                Text(item.category.displayName)
                                    .scaledFont(size: 10.5, weight: .medium)
                                Image(systemName: "chevron.down")
                                    .scaledFont(size: 7.5, weight: .bold)
                                    .foregroundStyle(Color.secondary)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                            .overlay(
                                Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.6)
                                    .allowsHitTesting(false)
                            )
                            .foregroundStyle(Color.primary)
                            .contentShape(Capsule())
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Change product category")
                    }
                    .scaledFont(size: 11)
                    .foregroundStyle(Color.secondary)

                    // Price line
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(item.formattedCurrentPrice)
                            .scaledFont(size: 28, weight: .bold, design: .rounded)

                        if item.isDiscounted {
                            Text(item.formattedOriginalPrice)
                                .strikethrough()
                                .scaledFont(size: 14, design: .rounded)
                                .foregroundStyle(Color.secondary)
                        }

                        if let pct = item.discountPercent, pct > 0 {
                            badge("-\(pct)%", color: LiquidGlass.appleGreen)
                        }

                        if item.isTargetHit {
                            badge("Target Hit", symbol: "target", color: LiquidGlass.appleGreen)
                        } else if stats.verdict == .bestPriceEver {
                            badge("Historical Low", symbol: "star.fill", color: LiquidGlass.appleAmber)
                        }

                        if item.isOutOfStock {
                            badge("Out of Stock", color: LiquidGlass.appleRed)
                        }
                    }

                    if let err = item.lastError, !err.isEmpty {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .scaledFont(size: 11)
                            .foregroundStyle(LiquidGlass.appleAmber)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }

            // Action Toolbar Row (always keeps Delete visible even on narrow widths)
            ViewThatFits(in: .horizontal) {
                actionToolbar(item, compact: false)
                actionToolbar(item, compact: true)
            }

            // Priority & Groups row
            if viewModel.viewLayout.showPriorityPicker || !viewModel.groups.isEmpty {
                Divider().overlay(Color.primary.opacity(0.08))
                HStack(spacing: 12) {
                    if viewModel.viewLayout.showPriorityPicker {
                        let priorityColor = Color(hex: item.priorityColorHex)
                        HStack(spacing: 2) {
                            Text("Priority")
                                .scaledFont(size: 11, weight: .medium)
                                .foregroundStyle(Color.secondary)
                                .padding(.trailing, 3)
                            ForEach(1...5, id: \.self) { level in
                                Button {
                                    viewModel.updatePriority(item, priority: level)
                                } label: {
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(level <= item.priority ? priorityColor : Color.primary.opacity(0.16))
                                        .frame(width: 8, height: CGFloat(8 + level * 2))
                                        .frame(width: 14, height: 22, alignment: .bottom)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Priority \(level)/5")
                            }
                        }
                    }

                    if !viewModel.groups.isEmpty {
                        let memberSet = viewModel.groupMemberships[item.id]
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                ForEach(viewModel.groups) { group in
                                    let isMember = memberSet?.contains(group.id) == true
                                    let groupColor = Color(hex: group.colorHex)
                                    Button {
                                        viewModel.toggleGroupMembership(itemId: item.id, groupId: group.id)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Circle()
                                                .fill(groupColor)
                                                .frame(width: 6, height: 6)
                                            Text(group.name)
                                                .scaledFont(size: 10.5, weight: isMember ? .semibold : .regular)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(
                                            Capsule().fill(isMember ? groupColor.opacity(0.28) : Color.primary.opacity(0.07))
                                        )
                                        .overlay(
                                            Capsule().strokeBorder(isMember ? groupColor : Color.primary.opacity(0.12), lineWidth: 0.75)
                                                .allowsHitTesting(false)
                                        )
                                        .contentShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
        }
        .glassCard(cornerRadius: 16, padding: 15)
    }

    private func actionToolbar(_ item: TrackedItem, compact: Bool) -> some View {
        HStack(spacing: compact ? 6 : 8) {
            Button {
                viewModel.openInBrowser(item.url)
            } label: {
                if compact {
                    Image(systemName: "arrow.up.right.square")
                } else {
                    Label("Open", systemImage: "arrow.up.right.square")
                        .lineLimit(1)
                }
            }
            .buttonStyle(ApplePrimaryPillButtonStyle())
            .fixedSize()
            .help("Open store page in browser")

            Button {
                viewModel.copyToClipboard(item.url, label: "Product URL copied")
            } label: {
                if compact {
                    Image(systemName: "doc.on.doc")
                } else {
                    Label("Copy", systemImage: "doc.on.doc")
                        .lineLimit(1)
                }
            }
            .buttonStyle(AppleGlassButtonStyle())
            .fixedSize()
            .help("Copy product URL to clipboard")

            Button {
                viewModel.refreshSelected()
            } label: {
                if viewModel.isRefreshingSelected {
                    ProgressView().scaleEffect(0.55).frame(width: 14, height: 14)
                } else if compact {
                    Image(systemName: "arrow.clockwise")
                } else {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .lineLimit(1)
                }
            }
            .buttonStyle(AppleGlassButtonStyle())
            .fixedSize()
            .disabled(viewModel.isRefreshingSelected)
            .help("Refresh price")

            Button {
                viewModel.isCompareStoresOpen = true
            } label: {
                if compact {
                    Image(systemName: "magnifyingglass")
                } else {
                    Label("Compare", systemImage: "magnifyingglass")
                        .lineLimit(1)
                }
            }
            .buttonStyle(AppleGlassButtonStyle())
            .fixedSize()
            .help("Search other stores & comparison portals for cheaper prices")

            Button {
                viewModel.toggleFavorite(item)
            } label: {
                Image(systemName: item.isFavorite ? "star.fill" : "star")
                    .foregroundStyle(item.isFavorite ? LiquidGlass.appleAmber : Color.primary)
            }
            .buttonStyle(AppleGlassButtonStyle(isActive: item.isFavorite))
            .fixedSize()
            .help("Toggle favorite")

            Button {
                viewModel.toggleMute(item)
            } label: {
                Image(systemName: item.isMuted ? "bell.slash.fill" : "bell")
            }
            .buttonStyle(AppleGlassButtonStyle(isActive: item.isMuted))
            .fixedSize()
            .help(item.isMuted ? "Unmute alerts" : "Mute alerts")

            Spacer(minLength: 4)

            Button {
                viewModel.deleteItem(item)
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(LiquidGlass.appleRed)
            }
            .buttonStyle(AppleGlassButtonStyle())
            .fixedSize()
            .help("Delete item (⌘⌫)")
        }
    }

    private func badge(_ text: String, symbol: String? = nil, color: Color) -> some View {
        HStack(spacing: 3) {
            if let symbol {
                Image(systemName: symbol)
                    .scaledFont(size: 9.5, weight: .bold)
            }
            Text(text)
                .scaledFont(size: 11, weight: .semibold)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.18)))
    }

    // MARK: - Price Stats Strip

    private func priceStatsStrip(stats: PriceStatsSummary) -> some View {
        HStack(spacing: 10) {
            statTile("LOWEST", stats.formattedLow, color: LiquidGlass.appleGreen)
            statTile("AVERAGE", stats.formattedAvg, color: accent.primary)
            statTile("HIGHEST", stats.formattedHigh, color: LiquidGlass.appleAmber)
        }
    }

    private func statTile(_ label: String, _ value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .scaledFont(size: 9.5, weight: .semibold)
                .foregroundStyle(Color.secondary)
            Text(value)
                .scaledFont(size: 14, weight: .bold, design: .rounded)
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 12, padding: 10)
    }

    // MARK: - Target Price Alert Bar

    private func targetAlertBar(_ item: TrackedItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "target")
                    .foregroundStyle(LiquidGlass.appleGreen)
                Text("Target Alert")
                    .scaledFont(size: 12.5, weight: .semibold)
                    .lineLimit(1)

                TextField("e.g. 199.99", text: $drafts.targetDraft)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 108)
                    .onSubmit {
                        viewModel.updateTargetPrice(item, rawInput: drafts.targetDraft)
                    }

                Button("Set") {
                    viewModel.updateTargetPrice(item, rawInput: drafts.targetDraft)
                }
                .buttonStyle(ApplePrimaryPillButtonStyle())
                .fixedSize()

                if item.hasTargetPrice {
                    Button("Clear") {
                        if viewModel.updateTargetPrice(item, rawInput: "") {
                            drafts.targetDraft = ""
                        }
                    }
                    .buttonStyle(AppleGlassButtonStyle())
                    .fixedSize()
                }

                Spacer(minLength: 4)
            }

            if item.hasTargetPrice {
                Text(item.targetProgressText)
                    .scaledFont(size: 11.5, weight: .semibold)
                    .foregroundStyle(item.isTargetHit ? LiquidGlass.appleGreen : Color.secondary)
            }

            if viewModel.viewLayout.showTargetProgressBar && item.hasTargetPrice {
                ProgressView(value: item.targetProgressPercent, total: 100)
                    .tint(item.isTargetHit ? LiquidGlass.appleGreen : accent.primary)
            }
        }
        .glassCard(cornerRadius: 13, padding: 12)
    }

    // MARK: - Daily History Log

    private func historyLogSection(_ item: TrackedItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    withAnimation { viewModel.isHistoryLogExpanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: viewModel.isHistoryLogExpanded ? "chevron.down" : "chevron.right")
                            .scaledFont(size: 10, weight: .bold)
                        Text("Daily History Log (\(viewModel.selectedHistory.count))")
                            .scaledFont(size: 12.5, weight: .semibold)
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    viewModel.exportSelectedHistoryCSV()
                } label: {
                    Label("Export CSV", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(AppleGlassButtonStyle())
                .disabled(viewModel.selectedHistory.isEmpty)
            }

            if viewModel.isHistoryLogExpanded {
                if viewModel.selectedHistory.isEmpty {
                    Text("No history recorded yet.")
                        .scaledFont(size: 12)
                        .foregroundStyle(Color.secondary)
                } else {
                    let ascending = viewModel.selectedHistory
                    let rows: [(point: PricePoint, deltaCents: Int?)] = ascending.enumerated().map { idx, pt in
                        let delta: Int? = idx > 0 ? (pt.priceCents - ascending[idx - 1].priceCents) : nil
                        return (point: pt, deltaCents: delta)
                    }.reversed()

                    LazyVStack(spacing: 4) {
                        HStack(spacing: 12) {
                            Text("DATE")
                                .frame(alignment: .leading)
                            Spacer()
                            Text("CHANGE")
                                .frame(width: 90, alignment: .trailing)
                            Text("PRICE")
                                .frame(width: 130, alignment: .trailing)
                        }
                        .scaledFont(size: 9.5, weight: .semibold)
                        .foregroundStyle(Color.secondary)
                        .padding(.bottom, 2)

                        Divider().overlay(Color.primary.opacity(0.08))

                        ForEach(rows, id: \.point.id) { row in
                            let pt = row.point
                            HStack(spacing: 12) {
                                Text(pt.recordedDate)
                                    .scaledFont(size: 11.5, design: .monospaced)
                                    .foregroundStyle(Color.secondary)

                                Spacer()

                                historyChangeText(deltaCents: row.deltaCents, currency: item.currency)
                                    .frame(width: 90, alignment: .trailing)

                                HStack(spacing: 6) {
                                    if let orig = pt.originalPriceCents, orig > pt.priceCents {
                                        Text(CurrencyFormatter.formatCents(orig, currency: item.currency))
                                            .strikethrough()
                                            .scaledFont(size: 11)
                                            .foregroundStyle(Color.secondary.opacity(0.75))
                                    }
                                    Text(CurrencyFormatter.formatCents(pt.priceCents, currency: item.currency))
                                        .scaledFont(size: 12, weight: .semibold, design: .rounded)
                                }
                                .frame(width: 130, alignment: .trailing)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
        }
        .glassCard(cornerRadius: 13, padding: 12)
    }

    private func historyChangeText(deltaCents: Int?, currency: String) -> some View {
        let label: String
        let color: Color
        if let delta = deltaCents, delta != 0 {
            if delta < 0 {
                label = "-\(CurrencyFormatter.formatCents(abs(delta), currency: currency))"
                color = LiquidGlass.appleGreen
            } else {
                label = "+\(CurrencyFormatter.formatCents(delta, currency: currency))"
                color = LiquidGlass.appleRed
            }
        } else {
            label = "—"
            color = Color.secondary.opacity(0.7)
        }
        return Text(label)
            .scaledFont(size: 11.5, weight: (deltaCents ?? 0) != 0 ? .semibold : .regular, design: .rounded)
            .foregroundStyle(color)
    }

    // MARK: - Comparison Sources

    private func comparisonSourcesCard(_ item: TrackedItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Other Tracked Stores (\(viewModel.selectedSources.count))", systemImage: "chart.line.uptrend.xyaxis")
                    .scaledFont(size: 12.5, weight: .semibold)
                Spacer()
                Button {
                    viewModel.isCompareStoresOpen = true
                } label: {
                    Label("Add / Compare", systemImage: "plus")
                }
                .buttonStyle(AppleGlassButtonStyle())
            }

            if viewModel.selectedSources.isEmpty {
                Text("Add competing stores to overlay their prices on the history graph.")
                    .scaledFont(size: 11.5)
                    .foregroundStyle(Color.secondary)
            } else {
                ForEach(viewModel.selectedSources) { src in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color(hex: src.displayColorHex(primaryHex: accent.primaryHex)))
                            .frame(width: 8, height: 8)
                        Text(src.sourceName)
                            .scaledFont(size: 12, weight: .medium)
                        Spacer()
                        Text(src.formattedCurrentPrice)
                            .scaledFont(size: 12, weight: .bold, design: .rounded)
                        Button {
                            viewModel.openInBrowser(src.url)
                        } label: {
                            Image(systemName: "arrow.up.right")
                                .scaledFont(size: 10.5)
                                .padding(4)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Open \(src.sourceName)")
                        Button {
                            viewModel.deleteComparisonSource(src)
                        } label: {
                            Image(systemName: "xmark")
                                .scaledFont(size: 10.5)
                                .foregroundStyle(Color.secondary)
                                .padding(4)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Remove \(src.sourceName)")
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .glassCard(cornerRadius: 13, padding: 12)
    }

    // MARK: - Notes Card

    private func notesCard(_ item: TrackedItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Notes", systemImage: "note.text")
                    .scaledFont(size: 12.5, weight: .semibold)
                Spacer()
                Button("Save Notes") {
                    viewModel.updateNotes(item, notes: drafts.notesDraft)
                }
                .buttonStyle(AppleGlassButtonStyle())
            }
            TextEditor(text: $drafts.notesDraft)
                .scaledFont(size: 12.5)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 68, maxHeight: 140)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )
        }
        .glassCard(cornerRadius: 13, padding: 12)
    }
}

// MARK: - Live Store Page Preview Section (v0.9.1)

private final class StorePreviewResizeState: ObservableObject {
    @Published var isHoveringGrip: Bool = false
    @Published var isDraggingGrip: Bool = false
    @Published var liveHeight: CGFloat? = nil
    var startHeight: CGFloat = 420
    var startWindowFrame: NSRect? = nil
    var isResizeCursorActive: Bool = false
    var lastWindowResizeTime: CFAbsoluteTime = 0
}

private struct StorePagePreviewSectionView: View {
    @ObservedObject var viewModel: DashboardViewModel
    let item: TrackedItem
    @ObservedObject var controller: StorePagePreviewController
    let isMenuBarPopover: Bool

    @StateObject private var resizeState = StorePreviewResizeState()
    @Environment(\.accentPalette) private var accent
    @Environment(\.colorScheme) private var colorScheme

    private var displayedHeight: CGFloat {
        resizeState.liveHeight ?? CGFloat(viewModel.settings.storePagePreviewHeight)
    }

    private var maxAllowedPreviewHeight: CGFloat {
        let screenHeight = (viewModel.resolveMainWindow()?.screen ?? NSScreen.main)?.visibleFrame.height ?? 900
        return min(1100, max(420, (screenHeight - 160).rounded()))
    }

    var body: some View {
        VStack(spacing: 8) {
            // Collapsible Pill-Bar Header
            HStack(spacing: 8) {
                Button {
                    viewModel.toggleStorePagePreviewExpanded(isMenuBarPopover: isMenuBarPopover)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "globe")
                            .scaledFont(size: 12, weight: .semibold)
                            .foregroundStyle(accent.primary)

                        Text("Store Page Preview")
                            .scaledFont(size: 12.5, weight: .semibold)
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)

                        Text(item.shopId)
                            .scaledFont(size: 10.5, weight: .medium)
                            .foregroundStyle(Color.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.08)).allowsHitTesting(false))
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Image(systemName: viewModel.settings.storePagePreviewExpanded ? "chevron.down" : "chevron.right")
                            .scaledFont(size: 10, weight: .bold)
                            .foregroundStyle(Color.secondary)
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(viewModel.settings.storePagePreviewExpanded ? "Collapse store page preview" : "Expand live store page preview")

                if viewModel.settings.storePagePreviewExpanded {
                    Button {
                        viewModel.reloadStorePagePreview(isMenuBarPopover: isMenuBarPopover)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(AppleGlassButtonStyle())
                    .help("Reload store page")
                }

                Button {
                    viewModel.openStorePagePreviewFullscreen(isMenuBarPopover: isMenuBarPopover)
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(AppleGlassButtonStyle())
                .help("Open fullscreen preview")

                Button {
                    viewModel.toggleStorePreviewSettings(anchoredTop: false)
                } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(
                    AppleGlassButtonStyle(
                        isActive: viewModel.isStorePreviewSettingsOpen && !viewModel.storePreviewSettingsAnchoredTop
                    )
                )
                .help("Store page preview settings")

                Button {
                    viewModel.openInBrowser(item.url)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .buttonStyle(AppleGlassButtonStyle())
                .help("Open store page in default browser")
            }
            .glassCard(cornerRadius: 12, padding: 10)

            if viewModel.settings.storePagePreviewExpanded {
                VStack(spacing: 0) {
                    resizeGrip

                    GeometryReader { geo in
                        let targetWidth: CGFloat = {
                            if let ratio = viewModel.storePagePreviewAspectRatioValue {
                                return min(geo.size.width, max(280, (displayedHeight * ratio).rounded()))
                            }
                            return geo.size.width
                        }()

                        ZStack {
                            StorePreviewHostView(
                                slot: StorePreviewSlot(isMenuBarPopover: isMenuBarPopover, isFullscreen: false),
                                controller: controller,
                                cornerRadius: 8
                            )
                            .frame(width: targetWidth, height: displayedHeight)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(colorScheme == .dark ? Color.black.opacity(0.28) : Color.white)
                                    .allowsHitTesting(false)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                                    .allowsHitTesting(false)
                            )

                            if controller.isLoading || !controller.statusText.isEmpty {
                                HStack(spacing: 8) {
                                    if controller.isLoading {
                                        ProgressView()
                                            .controlSize(.small)
                                            .scaleEffect(0.78)
                                    }
                                    if !controller.statusText.isEmpty {
                                        Text(controller.statusText)
                                            .scaledFont(size: 11.5, weight: .medium)
                                            .foregroundStyle(Color.primary)
                                            .lineLimit(2)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(colorScheme == .dark ? Color(hex: "#1C212E").opacity(0.92) : Color.white.opacity(0.95))
                                        .allowsHitTesting(false)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(LiquidGlass.adaptiveBorder(for: colorScheme), lineWidth: 0.75)
                                        .allowsHitTesting(false)
                                )
                                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.30 : 0.10), radius: 6, y: 3)
                                .allowsHitTesting(false)
                            }
                        }
                        .frame(width: targetWidth, height: displayedHeight)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    }
                    .frame(height: displayedHeight)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 6)
                }
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(colorScheme == .dark ? Color.white.opacity(0.05) : Color.white.opacity(0.68))
                        .allowsHitTesting(false)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(LiquidGlass.adaptiveBorder(for: colorScheme), lineWidth: 0.85)
                        .allowsHitTesting(false)
                )
            }
        }
        .onAppear {
            viewModel.syncStorePagePreview(isMenuBarPopoverOverride: isMenuBarPopover)
        }
    }

    private func resetResizeCursorIfNeeded() {
        if resizeState.isResizeCursorActive {
            NSCursor.arrow.set()
            resizeState.isResizeCursorActive = false
        }
    }

    private var resizeGrip: some View {
        let isActive = resizeState.isHoveringGrip || resizeState.isDraggingGrip
        return ZStack {
            Capsule()
                .fill(isActive ? accent.primary.opacity(0.85) : Color.primary.opacity(0.20))
                .frame(width: isActive ? 54 : 44, height: 3.5)

            if resizeState.isDraggingGrip {
                Text("\(Int(displayedHeight.rounded())) pt")
                    .scaledFont(size: 9.5, weight: .semibold, design: .monospaced)
                    .foregroundStyle(accent.primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(accent.soft).allowsHitTesting(false))
                    .offset(x: 62)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 14)
        .contentShape(Rectangle())
        .onHover { hovering in
            if resizeState.isHoveringGrip != hovering {
                resizeState.isHoveringGrip = hovering
            }
            if hovering {
                if !resizeState.isResizeCursorActive {
                    NSCursor.resizeUpDown.set()
                    resizeState.isResizeCursorActive = true
                }
            } else if !resizeState.isDraggingGrip {
                resetResizeCursorIfNeeded()
            }
        }
        .onDisappear {
            resetResizeCursorIfNeeded()
        }
        .onTapGesture(count: 2) {
            viewModel.resetStorePagePreviewHeight()
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if !resizeState.isDraggingGrip {
                        resizeState.isDraggingGrip = true
                        resizeState.startHeight = CGFloat(viewModel.settings.storePagePreviewHeight)
                        resizeState.startWindowFrame = viewModel.resolveMainWindow()?.frame
                        resizeState.lastWindowResizeTime = 0
                    }
                    // Dragging upward (negative y translation) grows the preview height.
                    // Keep height mutation local to resizeState during drag so only this section re-renders.
                    let delta = -value.translation.height
                    let proposed = min(maxAllowedPreviewHeight, max(220, resizeState.startHeight + delta))
                    if let current = resizeState.liveHeight {
                        if abs(current - proposed) >= 1 {
                            resizeState.liveHeight = proposed
                        }
                    } else {
                        resizeState.liveHeight = proposed
                    }
                    if !isMenuBarPopover, let startFrame = resizeState.startWindowFrame {
                        let growth = proposed - resizeState.startHeight
                        if growth > 0 {
                            let now = CFAbsoluteTimeGetCurrent()
                            if now - resizeState.lastWindowResizeTime >= 0.032 {
                                resizeState.lastWindowResizeTime = now
                                _ = viewModel.growMainWindowForPreviewResize(
                                    startWindowFrame: startFrame,
                                    previewGrowth: growth,
                                    newPreviewHeight: proposed,
                                    persistWindowSize: false
                                )
                            }
                        }
                    }
                }
                .onEnded { _ in
                    let finalHeight = displayedHeight
                    let startHeight = resizeState.startHeight
                    let startFrame = resizeState.startWindowFrame
                    resizeState.isDraggingGrip = false
                    resizeState.liveHeight = nil
                    resizeState.startWindowFrame = nil
                    viewModel.setStorePagePreviewHeight(Int(finalHeight.rounded()), persist: true)
                    if !isMenuBarPopover, let startFrame {
                        _ = viewModel.growMainWindowForPreviewResize(
                            startWindowFrame: startFrame,
                            previewGrowth: max(0, finalHeight - startHeight),
                            newPreviewHeight: finalHeight,
                            persistWindowSize: true
                        )
                    }
                    if !resizeState.isHoveringGrip {
                        resetResizeCursorIfNeeded()
                    }
                }
        )
        .help("Drag up or down to resize preview height (double-click to reset to 420 pt)")
    }
}
