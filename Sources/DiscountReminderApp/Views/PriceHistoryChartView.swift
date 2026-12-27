import AppKit
import Charts
import DiscountReminderCore
import SwiftUI

private final class ChartInteractionState: ObservableObject {
    enum ActiveDragMode {
        case none
        case placingAlert
        case draggingTarget
        case panning
    }

    /// Snapped primary point ID currently under the cursor (only changes when moving across discrete data points).
    @Published var hoveredPointId: String?
    @Published var zoomFactor: Double = 1.0
    @Published var panOffsetX: TimeInterval = 0
    @Published var isHoveredChart: Bool = false

    // Place Alert on Graph mode
    @Published var isPlacingAlert: Bool = false
    @Published var hoverPriceCents: Int?

    // Draggable target line state
    @Published var isHoveringTargetLine: Bool = false
    @Published var isHoveringTargetClearButton: Bool = false
    @Published var targetLineCanvasY: CGFloat? = nil
    @Published var draggingTargetPriceCents: Int?

    // Gesture bookkeeping
    var dragMode: ActiveDragMode = .none
    var frozenDragYDomain: ClosedRange<Double>?
    var panStartOffsetX: TimeInterval = 0
    var panStartXSpan: TimeInterval = 0

    // Bottom-edge height resize state (stored in unscaled points matching settings.chartHeight)
    @Published var liveChartHeight: CGFloat?
    @Published var isHoveringResizeHandle: Bool = false
    var resizeStartHeight: CGFloat = 220

    // Interactive legend & inline add source
    @Published var hiddenSourceIds: Set<Int64> = []
    @Published var hoveredSourceId: Int64?
    @Published var isAddSourceOpen: Bool = false
    @Published var newSourceURL: String = ""
    @Published var isAddingSource: Bool = false

    func resetForItemChange() {
        if hoveredPointId != nil { hoveredPointId = nil }
        if zoomFactor != 1.0 { zoomFactor = 1.0 }
        if panOffsetX != 0 { panOffsetX = 0 }
        if isPlacingAlert { isPlacingAlert = false }
        if hoverPriceCents != nil { hoverPriceCents = nil }
        if isHoveringTargetLine { isHoveringTargetLine = false }
        if isHoveringTargetClearButton { isHoveringTargetClearButton = false }
        if targetLineCanvasY != nil { targetLineCanvasY = nil }
        if draggingTargetPriceCents != nil { draggingTargetPriceCents = nil }
        dragMode = .none
        frozenDragYDomain = nil
        panStartOffsetX = 0
        panStartXSpan = 0
        if !hiddenSourceIds.isEmpty { hiddenSourceIds.removeAll() }
        if hoveredSourceId != nil { hoveredSourceId = nil }
        if isAddSourceOpen { isAddSourceOpen = false }
        if !newSourceURL.isEmpty { newSourceURL = "" }
        if isAddingSource { isAddingSource = false }
    }

    func resetZoomAndPan() {
        if zoomFactor != 1.0 { zoomFactor = 1.0 }
        if panOffsetX != 0 { panOffsetX = 0 }
        panStartOffsetX = 0
        panStartXSpan = 0
    }
}

private final class PassThroughMonitorView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

private struct ChartScrollWheelMonitor: NSViewRepresentable {
    let isHovered: Bool
    let canZoomOut: Bool
    let canPanHorizontally: Bool
    let onZoomDelta: (Double) -> Void
    let onHorizontalPanDelta: (Double) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = PassThroughMonitorView()
        context.coordinator.hostView = view
        sync(context.coordinator)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.hostView = nsView
        sync(context.coordinator)
    }

    private func sync(_ coordinator: Coordinator) {
        coordinator.canZoomOut = canZoomOut
        coordinator.canPanHorizontally = canPanHorizontally
        coordinator.onZoomDelta = onZoomDelta
        coordinator.onHorizontalPanDelta = onHorizontalPanDelta
        if isHovered {
            coordinator.installMonitorIfNeeded()
        } else {
            coordinator.removeMonitor()
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.removeMonitor()
        coordinator.hostView = nil
    }

    final class Coordinator: NSObject {
        weak var hostView: NSView?
        var monitor: Any?
        var canZoomOut: Bool = false
        var canPanHorizontally: Bool = false
        var onZoomDelta: ((Double) -> Void)?
        var onHorizontalPanDelta: ((Double) -> Void)?

        func installMonitorIfNeeded() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self = self,
                      let hostView = self.hostView,
                      let window = hostView.window,
                      event.window === window else {
                    return event
                }
                let localPoint = hostView.convert(event.locationInWindow, from: nil)
                guard hostView.bounds.contains(localPoint) else {
                    return event
                }

                let dx = Double(event.scrollingDeltaX)
                let dy = Double(event.scrollingDeltaY)

                if abs(dx) > abs(dy) && abs(dx) > 0.25 {
                    guard self.canPanHorizontally else { return event }
                    self.onHorizontalPanDelta?(dx)
                    return nil
                }

                guard abs(dy) > 0.01 else { return event }
                let zoomDelta = event.hasPreciseScrollingDeltas ? dy * 0.012 : dy * 0.14
                if zoomDelta < 0 && !self.canZoomOut {
                    return event
                }
                self.onZoomDelta?(zoomDelta)
                return nil
            }
        }

        func removeMonitor() {
            if let existing = monitor {
                NSEvent.removeMonitor(existing)
                monitor = nil
            }
        }

        deinit {
            removeMonitor()
        }
    }
}

private struct LegendFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 6

    typealias Cache = [CGSize]

    func makeCache(subviews: Subviews) -> [CGSize] {
        subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func updateCache(_ cache: inout [CGSize], subviews: Subviews) {
        cache = subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) -> CGSize {
        if cache.count != subviews.count {
            cache = subviews.map { $0.sizeThatFits(.unspecified) }
        }
        let maxWidth = proposal.width ?? .greatestFiniteMagnitude
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for size in cache {
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            usedWidth = max(usedWidth, currentX + size.width)
            currentX += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }

        return CGSize(width: usedWidth, height: currentY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) {
        if cache.count != subviews.count {
            cache = subviews.map { $0.sizeThatFits(.unspecified) }
        }
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for (index, subview) in subviews.enumerated() {
            let size = cache[index]
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                proposal: ProposedViewSize(size)
            )
            currentX += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Places [titleGroup] on the left and [controlsGroup] on the right in a single row when they fit,
/// or stacks them vertically when narrow — evaluating each child only once (unlike `ViewThatFits`).
private struct SplitOrStackHeaderLayout: Layout {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 6

    typealias Cache = [CGSize]

    func makeCache(subviews: Subviews) -> [CGSize] {
        subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func updateCache(_ cache: inout [CGSize], subviews: Subviews) {
        cache = subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) -> CGSize {
        if cache.count != subviews.count {
            cache = subviews.map { $0.sizeThatFits(.unspecified) }
        }
        guard cache.count == 2 else {
            let first = cache.first ?? .zero
            return CGSize(width: proposal.width ?? first.width, height: first.height)
        }
        let left = cache[0]
        let right = cache[1]
        let availableWidth = proposal.width ?? (left.width + horizontalSpacing + right.width)
        if left.width + horizontalSpacing + right.width <= availableWidth {
            return CGSize(width: availableWidth, height: max(left.height, right.height))
        }
        return CGSize(width: availableWidth, height: left.height + verticalSpacing + right.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) {
        if cache.count != subviews.count {
            cache = subviews.map { $0.sizeThatFits(.unspecified) }
        }
        guard subviews.count == 2 else {
            for (index, subview) in subviews.enumerated() {
                subview.place(at: bounds.origin, proposal: ProposedViewSize(cache[index]))
            }
            return
        }
        let left = cache[0]
        let right = cache[1]
        if left.width + horizontalSpacing + right.width <= bounds.width {
            let rowHeight = max(left.height, right.height)
            subviews[0].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY + (rowHeight - left.height) * 0.5),
                proposal: ProposedViewSize(left)
            )
            subviews[1].place(
                at: CGPoint(x: bounds.maxX - right.width, y: bounds.minY + (rowHeight - right.height) * 0.5),
                proposal: ProposedViewSize(right)
            )
        } else {
            subviews[0].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY),
                proposal: ProposedViewSize(width: min(left.width, bounds.width), height: left.height)
            )
            subviews[1].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY + left.height + verticalSpacing),
                proposal: ProposedViewSize(width: min(right.width, bounds.width), height: right.height)
            )
        }
    }
}

public struct PriceHistoryChartView: View {
    @ObservedObject var viewModel: DashboardViewModel
    let item: TrackedItem
    @Environment(\.accentPalette) private var accent
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.uiScale) private var uiScale

    @StateObject private var interaction = ChartInteractionState()

    private static let darkCanvasColor = Color(hex: "#161922")
    private static let darkAxisLabelColor = Color(hex: "#CBD5E1")
    private static let lightAxisLabelColor = Color(hex: "#334155")
    private static let lightSlateColor = Color(hex: "#0F172A")
    private static let darkTooltipFill = Color(hex: "#1C212E").opacity(0.95)
    private static let lightTooltipFill = Color.white.opacity(0.96)
    private static let deltaGreenColor = Color(hex: "#10B981")
    private static let deltaRedColor = Color(hex: "#F87171")
    private static let deltaNeutralColor = Color(hex: "#9CA3AF")
    private static let clearBadgeColor = Color(hex: "#F59E0B")

    private var isGraphDark: Bool {
        viewModel.isEffectiveGraphDark(systemColorScheme: colorScheme)
    }

    private var graphCanvasColor: Color {
        isGraphDark ? Self.darkCanvasColor : Color.white
    }

    private var graphAxisLabelColor: Color {
        isGraphDark ? Self.darkAxisLabelColor : Self.lightAxisLabelColor
    }

    private var graphGridColor: Color {
        isGraphDark ? Color.white.opacity(0.10) : Self.lightSlateColor.opacity(0.10)
    }

    private var graphCrosshairColor: Color {
        isGraphDark ? Color.white.opacity(0.45) : Self.lightSlateColor.opacity(0.40)
    }

    private static let minChartHeight: CGFloat = 150
    private static let maxChartHeight: CGFloat = 520
    private static let defaultChartHeight: Int = 220
    private static let minZoom: Double = 1.0
    private static let maxZoom: Double = 5.0

    public init(viewModel: DashboardViewModel, item: TrackedItem) {
        self.viewModel = viewModel
        self.item = item
    }

    private struct ChartSeriesPoint: Identifiable {
        let id: String
        let seriesKey: String
        let seriesName: String
        let date: Date
        let dateLabel: String
        let price: Double
        let priceCents: Int
        let colorHex: String
    }

    private struct ExtraSourceSeries: Identifiable {
        let id: Int64
        let sourceName: String
        let colorHex: String
        let color: Color
        let points: [ChartSeriesPoint]
    }

    private struct ChartRenderSnapshot {
        let primaryPoints: [ChartSeriesPoint]
        let visibleExtraSources: [TrackedItemSource]
        let extraSourceSeries: [ExtraSourceSeries]
        let baseXDomain: ClosedRange<Date>
        let xDomain: ClosedRange<Date>
        let yDomain: ClosedRange<Double>
        let hoveredPoint: ChartSeriesPoint?
        let displayedTargetPriceCents: Int?
        let xAxisTicks: [Date]
        let isZoomedOrPanned: Bool
    }

    private var currentChartHeight: CGFloat {
        let logicalHeight = interaction.liveChartHeight ?? CGFloat(viewModel.settings.chartHeight)
        let scaled = logicalHeight * uiScale
        return min(Self.maxChartHeight * max(1.0, uiScale), max(Self.minChartHeight, scaled))
    }

    private func resolvedSourceColorHex(_ src: TrackedItemSource) -> String {
        src.displayColorHex(primaryHex: accent.primaryHex)
    }

    private func buildRenderSnapshot() -> ChartRenderSnapshot {
        let primaryKey = "primary-\(item.id)-\(item.shopId)"
        let primaryHex = accent.primaryHex
        let primary: [ChartSeriesPoint] = viewModel.filteredChartHistory.map { pt in
            ChartSeriesPoint(
                id: "main-\(pt.id)",
                seriesKey: primaryKey,
                seriesName: item.shopId,
                date: pt.date,
                dateLabel: pt.recordedDate,
                price: Double(pt.priceCents) / 100.0,
                priceCents: pt.priceCents,
                colorHex: primaryHex
            )
        }

        let visibleExtras = viewModel.selectedSources.filter { !interaction.hiddenSourceIds.contains($0.id) }
        var extraSeries: [ExtraSourceSeries] = []
        extraSeries.reserveCapacity(visibleExtras.count)
        let calendar = Calendar.current

        for src in visibleExtras {
            let colorHex = resolvedSourceColorHex(src)
            let key = "src-\(src.id)-\(src.sourceName)"
            let history = viewModel.selectedSourceHistory[src.id] ?? []
            var points: [ChartSeriesPoint] = history.map { pt in
                let converted = CurrencyFormatter.convertCents(pt.priceCents, from: src.currency, to: item.currency)
                return ChartSeriesPoint(
                    id: "src-\(src.id)-\(pt.id)",
                    seriesKey: key,
                    seriesName: src.sourceName,
                    date: pt.date,
                    dateLabel: pt.recordedDate,
                    price: Double(converted) / 100.0,
                    priceCents: converted,
                    colorHex: colorHex
                )
            }
            if points.isEmpty, let priceCents = src.currentPriceCents, priceCents > 0 {
                let refDate = src.lastCheckedUtc ?? src.createdUtc
                let dayDate = calendar.startOfDay(for: refDate)
                let dateLabel = DateFormatting.dateOnlyString(from: refDate)
                let converted = CurrencyFormatter.convertCents(priceCents, from: src.currency, to: item.currency)
                points.append(ChartSeriesPoint(
                    id: "src-\(src.id)-snapshot-\(dateLabel)",
                    seriesKey: key,
                    seriesName: src.sourceName,
                    date: dayDate,
                    dateLabel: dateLabel,
                    price: Double(converted) / 100.0,
                    priceCents: converted,
                    colorHex: colorHex
                ))
            }
            if !points.isEmpty {
                extraSeries.append(ExtraSourceSeries(
                    id: src.id,
                    sourceName: src.sourceName,
                    colorHex: colorHex,
                    color: Color(hex: colorHex),
                    points: points
                ))
            }
        }

        // Compute baseXDomain in a single pass without intermediate array allocations
        var minDate: Date?
        var maxDate: Date?
        for pt in primary {
            if minDate == nil || pt.date < minDate! { minDate = pt.date }
            if maxDate == nil || pt.date > maxDate! { maxDate = pt.date }
        }
        for series in extraSeries {
            for pt in series.points {
                if minDate == nil || pt.date < minDate! { minDate = pt.date }
                if maxDate == nil || pt.date > maxDate! { maxDate = pt.date }
            }
        }

        let baseDomain: ClosedRange<Date>
        if let minD = minDate, let maxD = maxDate {
            let span = maxD.timeIntervalSince(minD)
            if span < 3_600 {
                let pad: TimeInterval = 43_200
                baseDomain = minD.addingTimeInterval(-pad)...maxD.addingTimeInterval(pad)
            } else {
                let pad = span * 0.05
                baseDomain = minD.addingTimeInterval(-pad)...maxD.addingTimeInterval(pad)
            }
        } else {
            let now = Date()
            baseDomain = now.addingTimeInterval(-86_400)...now
        }

        let baseSpan = max(1, baseDomain.upperBound.timeIntervalSince(baseDomain.lowerBound))
        let activeXDomain: ClosedRange<Date>
        if interaction.zoomFactor > Self.minZoom + 0.001 {
            let visibleSpan = baseSpan / interaction.zoomFactor
            let clampedPan = clampedPanOffset(interaction.panOffsetX, baseDomain: baseDomain, zoom: interaction.zoomFactor)
            let centerTime = baseDomain.lowerBound.timeIntervalSinceReferenceDate + baseSpan / 2.0 + clampedPan
            let low = Date(timeIntervalSinceReferenceDate: centerTime - visibleSpan / 2.0)
            let high = Date(timeIntervalSinceReferenceDate: centerTime + visibleSpan / 2.0)
            activeXDomain = low...high
        } else {
            activeXDomain = baseDomain
        }

        let displayedTarget: Int?
        if let dragging = interaction.draggingTargetPriceCents, dragging > 0 {
            displayedTarget = dragging
        } else if let target = item.targetPriceCents, target > 0 {
            displayedTarget = target
        } else {
            displayedTarget = nil
        }

        let activeYDomain: ClosedRange<Double>
        if let frozen = interaction.frozenDragYDomain {
            activeYDomain = frozen
        } else {
            var minP: Double?
            var maxP: Double?
            func includePrice(_ price: Double) {
                if minP == nil || price < minP! { minP = price }
                if maxP == nil || price > maxP! { maxP = price }
            }
            for pt in primary where pt.date >= activeXDomain.lowerBound && pt.date <= activeXDomain.upperBound {
                includePrice(pt.price)
            }
            for series in extraSeries {
                for pt in series.points where pt.date >= activeXDomain.lowerBound && pt.date <= activeXDomain.upperBound {
                    includePrice(pt.price)
                }
            }
            if minP == nil {
                for pt in primary { includePrice(pt.price) }
                for series in extraSeries {
                    for pt in series.points { includePrice(pt.price) }
                }
            }
            if let target = displayedTarget, target > 0 {
                includePrice(Double(target) / 100.0)
            }
            if let low = item.lowestPriceCents, low > 0, interaction.zoomFactor <= 1.25 {
                includePrice(Double(low) / 100.0)
            }
            if let lowVal = minP, let highVal = maxP {
                let span = max(highVal - lowVal, highVal * 0.08, 1.0)
                let low = max(0, lowVal - span * 0.14)
                let high = highVal + span * 0.16
                activeYDomain = low...max(low + 1.0, high)
            } else {
                activeYDomain = 0...100
            }
        }

        let hovered: ChartSeriesPoint?
        if !interaction.isPlacingAlert,
           interaction.draggingTargetPriceCents == nil,
           interaction.dragMode != .panning,
           let hoveredId = interaction.hoveredPointId {
            hovered = primary.first(where: { $0.id == hoveredId })
        } else {
            hovered = nil
        }

        let ticks = computeXAxisTickDates(
            for: activeXDomain,
            primaryPoints: primary,
            extraSeries: extraSeries
        )
        let zoomedOrPanned = interaction.zoomFactor > Self.minZoom + 0.001 || abs(interaction.panOffsetX) > 1

        return ChartRenderSnapshot(
            primaryPoints: primary,
            visibleExtraSources: visibleExtras,
            extraSourceSeries: extraSeries,
            baseXDomain: baseDomain,
            xDomain: activeXDomain,
            yDomain: activeYDomain,
            hoveredPoint: hovered,
            displayedTargetPriceCents: displayedTarget,
            xAxisTicks: ticks,
            isZoomedOrPanned: zoomedOrPanned
        )
    }

    private func computeXAxisTickDates(
        for domain: ClosedRange<Date>,
        primaryPoints: [ChartSeriesPoint],
        extraSeries: [ExtraSourceSeries]
    ) -> [Date] {
        let calendar = Calendar.current
        let lowerDay = calendar.startOfDay(for: domain.lowerBound)
        let upperDay = calendar.startOfDay(for: domain.upperBound)
        let span = domain.upperBound.timeIntervalSince(domain.lowerBound)

        // When all points fall on the same day or a ~24h padded range, emit only unique data dates
        if span <= 86_400 * 1.5 {
            var uniqueDays = Set<Date>()
            for pt in primaryPoints {
                uniqueDays.insert(calendar.startOfDay(for: pt.date))
            }
            for series in extraSeries {
                for pt in series.points {
                    uniqueDays.insert(calendar.startOfDay(for: pt.date))
                }
            }
            let sorted = uniqueDays.sorted().filter { $0 >= domain.lowerBound && $0 <= domain.upperBound }
            if !sorted.isEmpty {
                return sorted
            }
            return [calendar.startOfDay(for: domain.lowerBound.addingTimeInterval(span / 2))]
        }

        let visibleDays = max(1, Int(ceil(span / 86_400)))
        let stepDays = max(1, Int(ceil(Double(visibleDays) / 6.0)))
        var ticks: [Date] = []
        var cursor = lowerDay
        while cursor <= upperDay {
            if cursor >= domain.lowerBound && cursor <= domain.upperBound {
                ticks.append(cursor)
            }
            guard let next = calendar.date(byAdding: .day, value: stepDays, to: cursor) else { break }
            cursor = next
        }
        if ticks.isEmpty {
            ticks = [lowerDay]
        }
        return ticks
    }

    private func clampedPanOffset(
        _ proposed: TimeInterval,
        baseDomain: ClosedRange<Date>,
        zoom: Double? = nil
    ) -> TimeInterval {
        let baseSpan = max(1, baseDomain.upperBound.timeIntervalSince(baseDomain.lowerBound))
        let effectiveZoom = max(Self.minZoom, min(Self.maxZoom, zoom ?? interaction.zoomFactor))
        let visibleSpan = baseSpan / effectiveZoom
        let maxPan = max(0, (baseSpan - visibleSpan) / 2.0)
        return max(-maxPan, min(maxPan, proposed))
    }

    private func nearestPrimaryPointId(
        to targetDate: Date,
        in snapshot: ChartRenderSnapshot
    ) -> String? {
        guard !snapshot.primaryPoints.isEmpty else { return nil }
        var bestVisible: ChartSeriesPoint?
        var bestVisibleDist: TimeInterval = .greatestFiniteMagnitude
        var bestAny: ChartSeriesPoint?
        var bestAnyDist: TimeInterval = .greatestFiniteMagnitude

        for pt in snapshot.primaryPoints {
            let dist = abs(pt.date.timeIntervalSince(targetDate))
            if dist < bestAnyDist {
                bestAnyDist = dist
                bestAny = pt
            }
            if pt.date >= snapshot.xDomain.lowerBound && pt.date <= snapshot.xDomain.upperBound {
                if dist < bestVisibleDist {
                    bestVisibleDist = dist
                    bestVisible = pt
                }
            }
        }
        return (bestVisible ?? bestAny)?.id
    }

    private static let scrubDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "MMM d, yyyy"
        return df
    }()

    private func periodDelta(for snapshot: ChartRenderSnapshot) -> (text: String, color: Color)? {
        guard snapshot.primaryPoints.count >= 2,
              let first = snapshot.primaryPoints.first,
              let end = snapshot.hoveredPoint ?? snapshot.primaryPoints.last,
              first.priceCents > 0 else {
            return nil
        }
        let firstCents = first.priceCents
        let endCents = end.priceCents
        let diffCents = endCents - firstCents
        let pct = (Double(diffCents) / Double(max(1, firstCents))) * 100.0
        let rangeLabel = viewModel.chartRange.rawValue

        if diffCents < 0 {
            let formatted = CurrencyFormatter.formatCents(abs(diffCents), currency: item.currency)
            let pctText = String(format: "%.1f%%", pct)
            return ("▼ -\(formatted) (\(pctText)) · \(rangeLabel)", Self.deltaGreenColor)
        } else if diffCents > 0 {
            let formatted = CurrencyFormatter.formatCents(diffCents, currency: item.currency)
            let pctText = String(format: "+%.1f%%", pct)
            return ("▲ +\(formatted) (\(pctText)) · \(rangeLabel)", Self.deltaRedColor)
        } else {
            return ("• 0% · \(rangeLabel)", Self.deltaNeutralColor)
        }
    }

    private func hoveredExtraValues(for snapshot: ChartRenderSnapshot) -> [(id: Int64, name: String, color: Color, formatted: String)] {
        guard let hovered = snapshot.hoveredPoint else { return [] }
        var rows: [(id: Int64, name: String, color: Color, formatted: String)] = []
        for series in snapshot.extraSourceSeries {
            guard let nearest = series.points.min(by: {
                abs($0.date.timeIntervalSince(hovered.date)) < abs($1.date.timeIntervalSince(hovered.date))
            }) else {
                continue
            }
            if abs(nearest.date.timeIntervalSince(hovered.date)) <= 86_400 * 3 {
                rows.append((
                    series.id,
                    series.sourceName,
                    series.color,
                    CurrencyFormatter.formatCents(nearest.priceCents, currency: item.currency)
                ))
            }
        }
        return rows
    }

    public var body: some View {
        let snapshot = buildRenderSnapshot()
        let hasPoints = !snapshot.primaryPoints.isEmpty

        VStack(alignment: .leading, spacing: 10) {
            headerRow(snapshot: snapshot)

            if interaction.isPlacingAlert && hasPoints {
                HStack(spacing: 6) {
                    Image(systemName: "target")
                        .scaledFont(size: 11, weight: .semibold)
                        .foregroundStyle(LiquidGlass.appleGreen)
                    Text("Click anywhere on the chart to set your target price alert.")
                        .scaledFont(size: 11)
                        .foregroundStyle(Color.secondary)
                    Spacer()
                    if let preview = interaction.hoverPriceCents {
                        Text(CurrencyFormatter.formatCents(preview, currency: item.currency))
                            .scaledFont(size: 11, weight: .bold, design: .rounded)
                            .foregroundStyle(LiquidGlass.appleGreen)
                    }
                    Button("Cancel") {
                        interaction.isPlacingAlert = false
                        interaction.hoverPriceCents = nil
                    }
                    .scaledFont(size: 10.5, weight: .medium)
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(LiquidGlass.appleGreen.opacity(0.12))
                        .allowsHitTesting(false)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(LiquidGlass.appleGreen.opacity(0.35), lineWidth: 0.75)
                        .allowsHitTesting(false)
                )
            }

            if !hasPoints {
                VStack(spacing: 6) {
                    Image(systemName: "chart.xyaxis.line")
                        .scaledFont(size: 26)
                        .foregroundStyle(Color.secondary.opacity(0.6))
                    Text("Price history chart appears after the first price check.")
                        .scaledFont(size: 12)
                        .foregroundStyle(Color.secondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: currentChartHeight)
            } else {
                chartArea(snapshot: snapshot)
            }

            if viewModel.viewLayout.showGraphLegend {
                legendSection(snapshot: snapshot)
            }

            resizeHandle
        }
        .glassCard(cornerRadius: 15, padding: 14)
        .onChange(of: item.id) { _, _ in
            interaction.resetForItemChange()
        }
        .onChange(of: viewModel.chartRange) { _, _ in
            interaction.resetZoomAndPan()
        }
    }

    // MARK: - Header

    private func headerRow(snapshot: ChartRenderSnapshot) -> some View {
        SplitOrStackHeaderLayout(horizontalSpacing: 8, verticalSpacing: 6) {
            headerTitleGroup(snapshot: snapshot)
            headerControlsGroup(snapshot: snapshot)
        }
    }

    private func headerTitleGroup(snapshot: ChartRenderSnapshot) -> some View {
        HStack(spacing: 6) {
            Text("Price History")
                .scaledFont(size: 13.5, weight: .semibold)
                .lineLimit(1)
                .fixedSize()

            if let delta = periodDelta(for: snapshot) {
                Text(delta.text)
                    .scaledFont(size: 10.5, weight: .semibold, design: .rounded)
                    .foregroundStyle(delta.color)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(delta.color.opacity(0.14)).allowsHitTesting(false))
                    .lineLimit(1)
                    .fixedSize()
            }

            if snapshot.isZoomedOrPanned {
                Text(String(format: "%.1f×", interaction.zoomFactor))
                    .scaledFont(size: 10, weight: .semibold, design: .monospaced)
                    .foregroundStyle(accent.primary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(accent.soft).allowsHitTesting(false))
                    .fixedSize()
            }
        }
    }

    private func headerControlsGroup(snapshot: ChartRenderSnapshot) -> some View {
        let isEmpty = snapshot.primaryPoints.isEmpty
        return HStack(spacing: 6) {
            // Set Alert on Graph toggle
            Button {
                interaction.isPlacingAlert.toggle()
                if !interaction.isPlacingAlert && interaction.hoverPriceCents != nil {
                    interaction.hoverPriceCents = nil
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "target")
                        .scaledFont(size: 10.5, weight: .semibold)
                    Text("Set Alert")
                        .scaledFont(size: 11, weight: .medium)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    Capsule().fill(interaction.isPlacingAlert ? accent.primary : Color.primary.opacity(0.08))
                        .allowsHitTesting(false)
                )
                .overlay(
                    Capsule().strokeBorder(
                        interaction.isPlacingAlert ? accent.primary.opacity(0.9) : Color.primary.opacity(0.12),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
                )
                .foregroundStyle(interaction.isPlacingAlert ? accent.buttonForeground : Color.primary)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .disabled(isEmpty)
            .opacity(isEmpty ? 0.40 : 1.0)
            .help(isEmpty ? "Refresh price once to enable setting an alert on the chart (or use Target Alert above)" : (interaction.isPlacingAlert ? "Click chart to place target alert (click again to cancel)" : "Place a target price alert directly on the graph"))

            // Timeframe Segmented Pills
            HStack(spacing: 2) {
                ForEach(ChartRange.allCases) { range in
                    Button {
                        if viewModel.chartRange != range {
                            viewModel.chartRange = range
                        }
                    } label: {
                        Text(range.rawValue)
                            .scaledFont(size: 11, weight: viewModel.chartRange == range ? .semibold : .medium)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Capsule().fill(viewModel.chartRange == range ? accent.primary : Color.clear)
                                    .allowsHitTesting(false)
                            )
                            .foregroundStyle(viewModel.chartRange == range ? accent.buttonForeground : Color.secondary)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }
            }
            .padding(2)
            .background(Capsule().fill(Color.primary.opacity(0.08)).allowsHitTesting(false))
            .fixedSize()

            // Zoom Controls
            HStack(spacing: 4) {
                let zoomOutDisabled = interaction.zoomFactor <= Self.minZoom + 0.001 || isEmpty
                Button {
                    applyZoomDelta(-0.5, baseDomain: snapshot.baseXDomain)
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                        .scaledFont(size: 11)
                        .padding(3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(zoomOutDisabled)
                .opacity(zoomOutDisabled ? 0.35 : 1.0)
                .help("Zoom out")

                let zoomInDisabled = interaction.zoomFactor >= Self.maxZoom - 0.001 || isEmpty
                Button {
                    applyZoomDelta(0.5, baseDomain: snapshot.baseXDomain)
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                        .scaledFont(size: 11)
                        .padding(3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(zoomInDisabled)
                .opacity(zoomInDisabled ? 0.35 : 1.0)
                .help("Zoom in (or scroll wheel over graph)")

                if snapshot.isZoomedOrPanned {
                    Button("Reset") {
                        interaction.resetZoomAndPan()
                    }
                    .scaledFont(size: 10.5, weight: .medium)
                    .buttonStyle(.plain)
                    .foregroundStyle(accent.primary)
                    .padding(.horizontal, 3)
                    .contentShape(Rectangle())
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.primary.opacity(0.08)).allowsHitTesting(false))
            .fixedSize()

            // Compact Help Badge
            Text("?")
                .scaledFont(size: 10, weight: .bold, design: .rounded)
                .foregroundStyle(Color.secondary)
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.primary.opacity(0.08)).allowsHitTesting(false))
                .overlay(
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                        .allowsHitTesting(false)
                )
                .help("Hover to scrub prices · Scroll to zoom · Drag when zoomed to pan · Click Set Alert or drag the green target line · Hover target line and click × to clear")
        }
    }

    // MARK: - Chart Area

    private func chartArea(snapshot: ChartRenderSnapshot) -> some View {
        let activeYDomain = snapshot.yDomain
        let activeXDomain = snapshot.xDomain
        let primary = snapshot.primaryPoints
        let primaryCount = primary.count
        let showPrimaryPoints = primaryCount <= 12
        let primarySymbolSize: CGFloat = primaryCount == 1 ? 42 : 24
        let areaTopOpacity: Double = snapshot.visibleExtraSources.isEmpty ? 0.38 : 0.16
        let accentPrimary = accent.primary
        let areaGradient = LinearGradient(
            colors: [accentPrimary.opacity(areaTopOpacity), accentPrimary.opacity(0.0)],
            startPoint: .top,
            endPoint: .bottom
        )
        let darkGraph = isGraphDark
        let gridColor = graphGridColor
        let axisLabelColor = graphAxisLabelColor

        return ZStack(alignment: .topLeading) {
            Chart {
                // Primary Area + Line (Apple Stocks styling)
                ForEach(primary) { pt in
                    AreaMark(
                        x: .value("Date", pt.date),
                        yStart: .value("Baseline", activeYDomain.lowerBound),
                        yEnd: .value("Price", pt.price)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(areaGradient)

                    LineMark(
                        x: .value("Date", pt.date),
                        y: .value("Price", pt.price),
                        series: .value("Store", pt.seriesKey)
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
                    .foregroundStyle(accentPrimary)

                    if showPrimaryPoints {
                        PointMark(
                            x: .value("Date", pt.date),
                            y: .value("Price", pt.price)
                        )
                        .foregroundStyle(accentPrimary)
                        .symbolSize(primarySymbolSize)
                    }
                }

                // Visible extra comparison sources (diamond markers remain visible even for single-point stores)
                ForEach(snapshot.extraSourceSeries) { series in
                    let showSeriesPoints = series.points.count <= 12
                    let seriesSymbolSize: CGFloat = series.points.count == 1 ? 52 : 36
                    let seriesColor = series.color
                    ForEach(series.points) { pt in
                        LineMark(
                            x: .value("Date", pt.date),
                            y: .value("Price", pt.price),
                            series: .value("Store", pt.seriesKey)
                        )
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 1.8, dash: [4, 3]))
                        .foregroundStyle(seriesColor)

                        if showSeriesPoints {
                            PointMark(
                                x: .value("Date", pt.date),
                                y: .value("Price", pt.price)
                            )
                            .symbol(.diamond)
                            .symbolSize(seriesSymbolSize)
                            .foregroundStyle(seriesColor)
                        }
                    }
                }

                // Existing / Dragging Target Price RuleMark
                if let targetCents = snapshot.displayedTargetPriceCents, targetCents > 0 {
                    let isDragging = interaction.draggingTargetPriceCents != nil
                    let isHighlighted = isDragging || interaction.isHoveringTargetLine || interaction.isHoveringTargetClearButton
                    let targetFormatted = CurrencyFormatter.formatCents(targetCents, currency: item.currency)

                    RuleMark(y: .value("Target", Double(targetCents) / 100.0))
                        .lineStyle(StrokeStyle(lineWidth: isHighlighted ? 2.0 : 1.3, dash: isDragging ? [6, 3] : [5, 4]))
                        .foregroundStyle(LiquidGlass.appleGreen.opacity(isHighlighted ? 1.0 : 0.85))
                        .annotation(position: .top, alignment: .trailing) {
                            HStack(spacing: 3) {
                                if isHighlighted {
                                    Image(systemName: "arrow.up.and.down")
                                        .scaledFont(size: 8.5, weight: .bold)
                                        .foregroundStyle(Color.white)
                                }
                                Text(isDragging ? "Set Target \(targetFormatted)" : "Target \(targetFormatted)")
                                    .scaledFont(size: 10, weight: .semibold)
                                    .foregroundStyle(isDragging ? Color.white : LiquidGlass.appleGreen)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule().fill(
                                    isDragging
                                        ? LiquidGlass.appleGreen
                                        : (darkGraph ? Color.black.opacity(0.68) : Color.white.opacity(0.92))
                                )
                            )
                        }
                }

                // Place Alert on Graph hover preview line
                if interaction.isPlacingAlert, let previewCents = interaction.hoverPriceCents, previewCents > 0 {
                    let previewFormatted = CurrencyFormatter.formatCents(previewCents, currency: item.currency)
                    RuleMark(y: .value("AlertPreview", Double(previewCents) / 100.0))
                        .lineStyle(StrokeStyle(lineWidth: 1.6, dash: [4, 3]))
                        .foregroundStyle(LiquidGlass.appleGreen)
                        .annotation(position: .top, alignment: .leading) {
                            HStack(spacing: 4) {
                                Image(systemName: "target")
                                    .scaledFont(size: 9, weight: .bold)
                                Text("Click to alert at \(previewFormatted)")
                                    .scaledFont(size: 10, weight: .semibold)
                            }
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(LiquidGlass.appleGreen))
                        }
                }

                // Historical Low RuleMark
                if let low = item.lowestPriceCents, low > 0, primaryCount > 1 {
                    RuleMark(y: .value("Low", Double(low) / 100.0))
                        .lineStyle(StrokeStyle(lineWidth: 1.0, dash: [2, 3]))
                        .foregroundStyle(LiquidGlass.appleAmber.opacity(0.75))
                }

                // Hover Crosshair
                if let hovered = snapshot.hoveredPoint {
                    RuleMark(x: .value("Selected", hovered.date))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .foregroundStyle(graphCrosshairColor)

                    PointMark(
                        x: .value("Selected", hovered.date),
                        y: .value("Price", hovered.price)
                    )
                    .foregroundStyle(darkGraph ? Color.white : Self.lightSlateColor)
                    .symbolSize(52)
                }
            }
            .chartXScale(domain: activeXDomain)
            .chartYScale(domain: activeYDomain)
            .chartPlotStyle { plotArea in
                plotArea.clipped()
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.75, dash: [4, 4]))
                        .foregroundStyle(gridColor)
                    AxisValueLabel {
                        if let doubleVal = value.as(Double.self) {
                            Text(CurrencyFormatter.formatCents(Int((doubleVal * 100).rounded()), currency: item.currency))
                                .scaledFont(size: 10)
                                .foregroundStyle(axisLabelColor)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: snapshot.xAxisTicks) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.75, dash: [4, 4]))
                        .foregroundStyle(gridColor.opacity(0.75))
                    AxisValueLabel {
                        if let d = value.as(Date.self) {
                            Text(d, format: .dateTime.month(.abbreviated).day())
                                .scaledFont(size: 10)
                                .foregroundStyle(axisLabelColor)
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle()
                        .fill(Color.clear)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                if !interaction.isHoveredChart {
                                    interaction.isHoveredChart = true
                                }
                                guard let plotFrame = proxy.plotFrame else { return }
                                let frame = geo[plotFrame]
                                let localX = location.x - frame.origin.x
                                let localY = location.y - frame.origin.y

                                if interaction.isPlacingAlert {
                                    if interaction.hoveredPointId != nil {
                                        interaction.hoveredPointId = nil
                                    }
                                    if interaction.isHoveringTargetLine {
                                        interaction.isHoveringTargetLine = false
                                    }
                                    let nextPrice = priceCents(
                                        atLocalY: localY,
                                        plotHeight: frame.height,
                                        proxy: proxy,
                                        domain: activeYDomain
                                    )
                                    if interaction.hoverPriceCents != nextPrice {
                                        interaction.hoverPriceCents = nextPrice
                                    }
                                    return
                                }

                                if interaction.dragMode == .none {
                                    let hoveringTarget: Bool
                                    if let target = item.targetPriceCents,
                                       target > 0,
                                       let targetY = proxy.position(forY: Double(target) / 100.0) {
                                        hoveringTarget = abs(localY - targetY) <= 14
                                        let canvasY = frame.origin.y + targetY + 6
                                        if let existingY = interaction.targetLineCanvasY {
                                            if abs(existingY - canvasY) > 0.5 {
                                                interaction.targetLineCanvasY = canvasY
                                            }
                                        } else {
                                            interaction.targetLineCanvasY = canvasY
                                        }
                                    } else {
                                        hoveringTarget = false
                                        if interaction.targetLineCanvasY != nil {
                                            interaction.targetLineCanvasY = nil
                                        }
                                    }
                                    if interaction.isHoveringTargetLine != hoveringTarget {
                                        interaction.isHoveringTargetLine = hoveringTarget
                                    }
                                    if let date: Date = proxy.value(atX: localX) {
                                        let nearestId = nearestPrimaryPointId(to: date, in: snapshot)
                                        if interaction.hoveredPointId != nearestId {
                                            interaction.hoveredPointId = nearestId
                                        }
                                    }
                                }
                            case .ended:
                                if interaction.isHoveredChart {
                                    interaction.isHoveredChart = false
                                }
                                if interaction.hoveredPointId != nil {
                                    interaction.hoveredPointId = nil
                                }
                                if interaction.isHoveringTargetLine {
                                    interaction.isHoveringTargetLine = false
                                }
                                if interaction.dragMode == .none && interaction.hoverPriceCents != nil {
                                    interaction.hoverPriceCents = nil
                                }
                            }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                                .onChanged { value in
                                    guard let plotFrame = proxy.plotFrame else { return }
                                    let frame = geo[plotFrame]
                                    let startLocalY = value.startLocation.y - frame.origin.y
                                    let localY = value.location.y - frame.origin.y

                                    if interaction.dragMode == .none {
                                        if interaction.isPlacingAlert {
                                            interaction.dragMode = .placingAlert
                                        } else if let target = item.targetPriceCents,
                                                  target > 0,
                                                  let targetY = proxy.position(forY: Double(target) / 100.0),
                                                  abs(startLocalY - targetY) <= 14 {
                                            interaction.dragMode = .draggingTarget
                                            interaction.frozenDragYDomain = activeYDomain
                                            if interaction.hoveredPointId != nil {
                                                interaction.hoveredPointId = nil
                                            }
                                        } else if interaction.zoomFactor > Self.minZoom + 0.001 || NSEvent.modifierFlags.contains(.shift) {
                                            interaction.dragMode = .panning
                                            interaction.panStartOffsetX = interaction.panOffsetX
                                            interaction.panStartXSpan = activeXDomain.upperBound.timeIntervalSince(activeXDomain.lowerBound)
                                            if interaction.hoveredPointId != nil {
                                                interaction.hoveredPointId = nil
                                            }
                                        } else {
                                            return
                                        }
                                    }

                                    switch interaction.dragMode {
                                    case .placingAlert:
                                        let nextPrice = priceCents(
                                            atLocalY: localY,
                                            plotHeight: frame.height,
                                            proxy: proxy,
                                            domain: activeYDomain
                                        )
                                        if interaction.hoverPriceCents != nextPrice {
                                            interaction.hoverPriceCents = nextPrice
                                        }
                                    case .draggingTarget:
                                        let frozen = interaction.frozenDragYDomain ?? activeYDomain
                                        let nextPrice = priceCents(
                                            atLocalY: localY,
                                            plotHeight: frame.height,
                                            proxy: proxy,
                                            domain: frozen
                                        )
                                        if interaction.draggingTargetPriceCents != nextPrice {
                                            interaction.draggingTargetPriceCents = nextPrice
                                        }
                                    case .panning:
                                        let width = max(1, Double(frame.width))
                                        let span = max(1, interaction.panStartXSpan)
                                        let deltaSeconds = -(Double(value.translation.width) / width) * span
                                        let nextPan = clampedPanOffset(
                                            interaction.panStartOffsetX + deltaSeconds,
                                            baseDomain: snapshot.baseXDomain
                                        )
                                        if abs(interaction.panOffsetX - nextPan) > 0.5 {
                                            interaction.panOffsetX = nextPan
                                        }
                                    case .none:
                                        break
                                    }
                                }
                                .onEnded { value in
                                    defer {
                                        interaction.dragMode = .none
                                        interaction.frozenDragYDomain = nil
                                    }

                                    guard let plotFrame = proxy.plotFrame else { return }
                                    let frame = geo[plotFrame]
                                    let localY = value.location.y - frame.origin.y

                                    if interaction.dragMode == .placingAlert || interaction.isPlacingAlert {
                                        if interaction.isPlacingAlert {
                                            let finalCents = priceCents(
                                                atLocalY: localY,
                                                plotHeight: frame.height,
                                                proxy: proxy,
                                                domain: activeYDomain
                                            ) ?? interaction.hoverPriceCents
                                            interaction.isPlacingAlert = false
                                            interaction.hoverPriceCents = nil
                                            if let cents = finalCents, cents > 0 {
                                                viewModel.updateTargetPriceCents(item, cents: cents)
                                            }
                                        }
                                        return
                                    }

                                    switch interaction.dragMode {
                                    case .placingAlert:
                                        break
                                    case .draggingTarget:
                                        if let committed = interaction.draggingTargetPriceCents, committed > 0 {
                                            viewModel.updateTargetPriceCents(item, cents: committed)
                                        }
                                        interaction.draggingTargetPriceCents = nil
                                    case .panning:
                                        break
                                    case .none:
                                        break
                                    }
                                }
                        )
                }
            }
            .background(
                ChartScrollWheelMonitor(
                    isHovered: interaction.isHoveredChart,
                    canZoomOut: interaction.zoomFactor > Self.minZoom + 0.001,
                    canPanHorizontally: interaction.zoomFactor > Self.minZoom + 0.001,
                    onZoomDelta: { delta in
                        applyZoomDelta(delta, baseDomain: snapshot.baseXDomain)
                    },
                    onHorizontalPanDelta: { dx in
                        let span = max(1, activeXDomain.upperBound.timeIntervalSince(activeXDomain.lowerBound))
                        let deltaSeconds = -(dx / 450.0) * span
                        let nextPan = clampedPanOffset(
                            interaction.panOffsetX + deltaSeconds,
                            baseDomain: snapshot.baseXDomain
                        )
                        if abs(interaction.panOffsetX - nextPan) > 0.5 {
                            interaction.panOffsetX = nextPan
                        }
                    }
                )
            )
            .frame(height: currentChartHeight)
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(graphCanvasColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        darkGraph ? Color.white.opacity(0.08) : Self.lightSlateColor.opacity(0.10),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            // Hover-to-delete × button on target price alert line (placed outside Chart DragGesture)
            if let targetCents = item.targetPriceCents,
               targetCents > 0,
               interaction.dragMode == .none,
               !interaction.isPlacingAlert,
               (interaction.isHoveringTargetLine || interaction.isHoveringTargetClearButton),
               let lineY = interaction.targetLineCanvasY {
                let clampedY = min(max(14, lineY), currentChartHeight - 10)
                Button {
                    interaction.isHoveringTargetLine = false
                    interaction.isHoveringTargetClearButton = false
                    interaction.targetLineCanvasY = nil
                    viewModel.updateTargetPriceCents(item, cents: nil)
                } label: {
                    Image(systemName: "xmark")
                        .scaledFont(size: 8.5, weight: .bold)
                        .foregroundStyle(Color.white)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Self.clearBadgeColor).allowsHitTesting(false))
                        .shadow(color: Color.black.opacity(0.28), radius: 3, x: 0, y: 1)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Clear target price alert")
                .onHover { hovering in
                    if interaction.isHoveringTargetClearButton != hovering {
                        interaction.isHoveringTargetClearButton = hovering
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 14)
                .offset(y: clampedY - 9)
            }

            if let hovered = snapshot.hoveredPoint {
                let extras = hoveredExtraValues(for: snapshot)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.scrubDateFormatter.string(from: hovered.date))
                        .scaledFont(size: 10, design: .monospaced)
                        .foregroundStyle(Color.secondary)
                    Text(CurrencyFormatter.formatCents(hovered.priceCents, currency: item.currency))
                        .scaledFont(size: 13, weight: .bold, design: .rounded)
                        .foregroundStyle(darkGraph ? Color.white : Self.lightSlateColor)
                    ForEach(extras, id: \.id) { extra in
                        HStack(spacing: 4) {
                            Circle()
                                .fill(extra.color)
                                .frame(width: 5.5, height: 5.5)
                            Text(extra.name)
                                .scaledFont(size: 9.5)
                                .foregroundStyle(Color.secondary)
                                .lineLimit(1)
                            Text(extra.formatted)
                                .scaledFont(size: 9.5, weight: .semibold, design: .rounded)
                                .foregroundStyle(darkGraph ? Color.white : Self.lightSlateColor)
                        }
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(darkGraph ? Self.darkTooltipFill : Self.lightTooltipFill)
                        .allowsHitTesting(false)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(
                            darkGraph ? Color.white.opacity(0.14) : Self.lightSlateColor.opacity(0.12),
                            lineWidth: 0.75
                        )
                        .allowsHitTesting(false)
                )
                .shadow(color: Color.black.opacity(darkGraph ? 0.30 : 0.10), radius: 6, y: 3)
                .padding(8)
                .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Interactive Legend & Inline Add Source

    private func legendSection(snapshot: ChartRenderSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            LegendFlowLayout(horizontalSpacing: 7, verticalSpacing: 6) {
                staticLegendChip(
                    title: item.shopId,
                    priceText: item.formattedCurrentPrice,
                    color: accent.primary
                )

                if let targetCents = snapshot.displayedTargetPriceCents, targetCents > 0 {
                    staticLegendChip(
                        title: "Target",
                        priceText: CurrencyFormatter.formatCents(targetCents, currency: item.currency),
                        color: LiquidGlass.appleGreen
                    )
                }

                if item.lowestPriceCents != nil {
                    staticLegendChip(
                        title: "Lowest",
                        priceText: item.formattedLowestPrice,
                        color: LiquidGlass.appleAmber
                    )
                }

                ForEach(viewModel.selectedSources) { src in
                    extraSourceLegendChip(src)
                }

                Button {
                    interaction.isAddSourceOpen.toggle()
                    if !interaction.isAddSourceOpen && !interaction.newSourceURL.isEmpty {
                        interaction.newSourceURL = ""
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: interaction.isAddSourceOpen ? "xmark" : "plus")
                            .scaledFont(size: 9.5, weight: .bold)
                        Text("Store")
                            .scaledFont(size: 10.5, weight: .medium)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(
                        Capsule().fill(interaction.isAddSourceOpen ? accent.soft : Color.primary.opacity(0.08))
                            .allowsHitTesting(false)
                    )
                    .overlay(
                        Capsule().strokeBorder(
                            interaction.isAddSourceOpen ? accent.primary.opacity(0.65) : Color.primary.opacity(0.14),
                            lineWidth: 0.75
                        )
                        .allowsHitTesting(false)
                    )
                    .foregroundStyle(interaction.isAddSourceOpen ? accent.primary : Color.primary)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Add a competing store URL directly to this graph")
            }

            if interaction.isAddSourceOpen {
                let addDisabled = interaction.newSourceURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                HStack(spacing: 6) {
                    Image(systemName: "link")
                        .scaledFont(size: 11)
                        .foregroundStyle(Color.secondary)

                    TextField("Paste store URL…", text: $interaction.newSourceURL)
                        .textFieldStyle(.plain)
                        .scaledFont(size: 11.5)
                        .onSubmit {
                            submitInlineSource()
                        }

                    if interaction.isAddingSource {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                    } else {
                        Button {
                            submitInlineSource()
                        } label: {
                            Text("Add")
                                .scaledFont(size: 11, weight: .semibold)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(accent.primary).allowsHitTesting(false))
                                .foregroundStyle(accent.buttonForeground)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(addDisabled)
                        .opacity(addDisabled ? 0.45 : 1.0)
                    }

                    Button {
                        interaction.isAddSourceOpen = false
                        interaction.newSourceURL = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .scaledFont(size: 12)
                            .foregroundStyle(Color.secondary)
                            .padding(3)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .allowsHitTesting(false)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                        .allowsHitTesting(false)
                )
            }
        }
    }

    private func staticLegendChip(title: String, priceText: String, color: Color) -> some View {
        HStack(spacing: 4.5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(title)
                .scaledFont(size: 10.5, weight: .medium)
                .foregroundStyle(Color.secondary)
            if !priceText.isEmpty && priceText != "—" {
                Text(priceText)
                    .scaledFont(size: 10.5, weight: .semibold, design: .rounded)
                    .foregroundStyle(Color.primary)
            }
        }
        .padding(.horizontal, 7.5)
        .padding(.vertical, 3.5)
        .background(Capsule().fill(Color.primary.opacity(0.05)).allowsHitTesting(false))
    }

    private func extraSourceLegendChip(_ src: TrackedItemSource) -> some View {
        let isHidden = interaction.hiddenSourceIds.contains(src.id)
        let isHovered = interaction.hoveredSourceId == src.id
        let dotColor = Color(hex: resolvedSourceColorHex(src))
        let convertedPrice = src.currentPriceCents.map {
            CurrencyFormatter.convertCents($0, from: src.currency, to: item.currency)
        }
        let priceLabel = CurrencyFormatter.formatCents(convertedPrice, currency: item.currency)

        return HStack(spacing: 4) {
            Button {
                if isHidden {
                    interaction.hiddenSourceIds.remove(src.id)
                } else {
                    interaction.hiddenSourceIds.insert(src.id)
                }
            } label: {
                HStack(spacing: 4.5) {
                    if isHidden {
                        Rectangle()
                            .strokeBorder(dotColor.opacity(0.6), lineWidth: 1.4)
                            .frame(width: 6.5, height: 6.5)
                            .rotationEffect(.degrees(45))
                    } else {
                        Rectangle()
                            .fill(dotColor)
                            .frame(width: 6.5, height: 6.5)
                            .rotationEffect(.degrees(45))
                    }

                    Text(src.sourceName)
                        .strikethrough(isHidden, color: Color.secondary)
                        .scaledFont(size: 10.5, weight: .medium)
                        .foregroundStyle(isHidden ? Color.secondary.opacity(0.6) : Color.secondary)

                    if priceLabel != "—" {
                        Text(priceLabel)
                            .scaledFont(size: 10.5, weight: .semibold, design: .rounded)
                            .foregroundStyle(isHidden ? Color.secondary.opacity(0.55) : Color.primary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isHidden ? "Show \(src.sourceName) on graph" : "Hide \(src.sourceName) on graph")

            Button {
                interaction.hiddenSourceIds.remove(src.id)
                viewModel.deleteComparisonSource(src)
            } label: {
                Text("×")
                    .scaledFont(size: 11.5, weight: .semibold)
                    .foregroundStyle(isHovered ? LiquidGlass.appleRed : Color.secondary.opacity(0.55))
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Remove \(src.sourceName)")
        }
        .padding(.horizontal, 7.5)
        .padding(.vertical, 3.5)
        .background(
            Capsule().fill(isHovered ? Color.primary.opacity(0.11) : Color.primary.opacity(isHidden ? 0.03 : 0.06))
                .allowsHitTesting(false)
        )
        .overlay(
            Capsule().strokeBorder(isHidden ? Color.primary.opacity(0.06) : dotColor.opacity(0.32), lineWidth: 0.75)
                .allowsHitTesting(false)
        )
        .onHover { hovering in
            if hovering {
                if interaction.hoveredSourceId != src.id {
                    interaction.hoveredSourceId = src.id
                }
            } else if interaction.hoveredSourceId == src.id {
                interaction.hoveredSourceId = nil
            }
        }
    }

    // MARK: - Bottom Resize Handle

    private var resizeHandle: some View {
        let isDragging = interaction.liveChartHeight != nil
        let isActive = isDragging || interaction.isHoveringResizeHandle

        return ZStack {
            Capsule()
                .fill(isActive ? accent.primary.opacity(0.80) : Color.primary.opacity(0.18))
                .frame(width: isActive ? 46 : 34, height: 3.5)

            if isDragging {
                Text("\(Int(currentChartHeight.rounded())) pt")
                    .scaledFont(size: 9.5, weight: .semibold, design: .monospaced)
                    .foregroundStyle(accent.primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(accent.soft))
                    .offset(x: 56)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 12)
        .contentShape(Rectangle())
        .onHover { hovering in
            if interaction.isHoveringResizeHandle != hovering {
                interaction.isHoveringResizeHandle = hovering
            }
        }
        .onTapGesture(count: 2) {
            viewModel.updateSettings { $0.chartHeight = Self.defaultChartHeight }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if interaction.liveChartHeight == nil {
                        interaction.resizeStartHeight = CGFloat(viewModel.settings.chartHeight)
                    }
                    let unscaledDelta = value.translation.height / max(0.5, uiScale)
                    let proposed = min(Self.maxChartHeight, max(Self.minChartHeight, interaction.resizeStartHeight + unscaledDelta))
                    if let current = interaction.liveChartHeight {
                        if abs(current - proposed) >= 1 {
                            interaction.liveChartHeight = proposed
                        }
                    } else {
                        interaction.liveChartHeight = proposed
                    }
                }
                .onEnded { _ in
                    let finalLogical = interaction.liveChartHeight ?? CGFloat(viewModel.settings.chartHeight)
                    interaction.liveChartHeight = nil
                    viewModel.updateSettings { $0.chartHeight = Int(finalLogical.rounded()) }
                }
        )
        .help("Drag to resize chart height (double-click to reset)")
    }

    // MARK: - Helpers

    private func applyZoomDelta(_ delta: Double, baseDomain: ClosedRange<Date>) {
        let nextZoom = max(Self.minZoom, min(Self.maxZoom, interaction.zoomFactor + delta))
        guard abs(nextZoom - interaction.zoomFactor) >= 0.0005 else { return }
        interaction.zoomFactor = nextZoom
        let nextPan: TimeInterval
        if nextZoom <= Self.minZoom + 0.001 {
            nextPan = 0
        } else {
            nextPan = clampedPanOffset(interaction.panOffsetX, baseDomain: baseDomain, zoom: nextZoom)
        }
        if abs(nextPan - interaction.panOffsetX) > 0.5 {
            interaction.panOffsetX = nextPan
        }
    }

    private func priceCents(
        atLocalY localY: CGFloat,
        plotHeight: CGFloat,
        proxy: ChartProxy,
        domain: ClosedRange<Double>
    ) -> Int? {
        let clampedY = min(max(0, localY), max(1, plotHeight))
        let rawPrice: Double
        if let value: Double = proxy.value(atY: clampedY) {
            rawPrice = value
        } else {
            let ratio = 1.0 - Double(clampedY / max(1, plotHeight))
            rawPrice = domain.lowerBound + ratio * (domain.upperBound - domain.lowerBound)
        }
        let clampedPrice = min(domain.upperBound, max(domain.lowerBound, rawPrice))
        let cents = Int((clampedPrice * 100.0).rounded())
        return max(1, cents)
    }

    private func submitInlineSource() {
        let trimmed = interaction.newSourceURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !interaction.isAddingSource else { return }
        interaction.isAddingSource = true
        let originalItemId = item.id
        let state = interaction
        let vm = viewModel
        Task { @MainActor in
            let added = await vm.addComparisonSource(url: trimmed, customName: nil)
            state.isAddingSource = false
            if added && vm.selectedItemId == originalItemId {
                state.newSourceURL = ""
                state.isAddSourceOpen = false
            }
        }
    }
}
